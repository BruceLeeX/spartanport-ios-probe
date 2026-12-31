#import "ProbeBridge.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <errno.h>
#import <pthread.h>
#import <stdarg.h>
#import <string.h>
#import <sys/mman.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
/* VK_KHR_portability_subset lives in vulkan_beta.h behind VK_ENABLE_BETA_EXTENSIONS. */
#ifndef VK_ENABLE_BETA_EXTENSIONS
#define VK_ENABLE_BETA_EXTENSIONS
#endif
#import <vulkan/vulkan.h>

#ifndef MAP_JIT
#define MAP_JIT 0x0800
#endif

typedef void (*JitWriteProtectFn)(int);

static JitWriteProtectFn jit_write_protect(void) {
    return (JitWriteProtectFn)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_np");
}

static void add_line(NSMutableString *out, NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    [out appendString:line];
    [out appendString:@"\n"];
}

static NSString *device_info(void) {
    NSMutableString *s = [NSMutableString string];
    UIDevice *dev = [UIDevice currentDevice];
    add_line(s, @"Device model: %@", dev.model);
    add_line(s, @"iOS version: %@", dev.systemVersion);

    struct utsname u;
    if (uname(&u) == 0) {
        add_line(s, @"Kernel: %s %s", u.sysname, u.release);
    }
    uint64_t mem = 0;
    size_t len = sizeof(mem);
    if (sysctlbyname("hw.memsize", &mem, &len, NULL, 0) == 0) {
        add_line(s, @"RAM: %.1f GB", (double)mem / (1024.0 * 1024.0 * 1024.0));
    }
    return s;
}

typedef id (*MTLCreateDefaultDeviceFn)(void);

static NSString *metal_probe(void) {
    NSMutableString *s = [NSMutableString string];
    MTLCreateDefaultDeviceFn create = (MTLCreateDefaultDeviceFn)dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice");
    add_line(s, @"MTLCreateSystemDefaultDevice symbol: %@", create ? @"FOUND" : @"MISSING");
    id dev = create ? create() : nil;
    add_line(s, @"MTLCreateSystemDefaultDevice: %@", dev ? @"PASS" : @"FAIL (nil)");
    if (dev) {
        add_line(s, @"Metal device: %@", dev);
    }
    return s;
}

static NSString *jit_alloc_probe(void) {
    NSMutableString *s = [NSMutableString string];
    const size_t page = 16384;

    void *direct = mmap(NULL, page, PROT_READ | PROT_WRITE | PROT_EXEC,
                        MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (direct == MAP_FAILED) {
        add_line(s, @"mmap RWX (direct PROT_EXEC): FAIL (errno=%d %s)", errno, strerror(errno));
    } else {
        memset(direct, 0xc0, 4);
        add_line(s, @"mmap RWX (direct PROT_EXEC): PASS");
        munmap(direct, page);
    }

    void *jit = mmap(NULL, page, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT, -1, 0);
    if (jit == MAP_FAILED) {
        add_line(s, @"mmap MAP_JIT: FAIL (errno=%d %s)", errno, strerror(errno));
    } else {
        add_line(s, @"mmap MAP_JIT: PASS (ptr=%p)", jit);
        munmap(jit, page);
    }

    JitWriteProtectFn protect = jit_write_protect();
    add_line(s, @"pthread_jit_write_protect_np: %@", protect ? @"available" : @"MISSING");
    return s;
}

static NSString *vulkan_probe(void) {
    NSMutableString *s = [NSMutableString string];

    uint32_t icount = 0;
    vkEnumerateInstanceExtensionProperties(NULL, &icount, NULL);
    VkExtensionProperties *iext = calloc(icount ? icount : 1, sizeof(*iext));
    VkInstance instance = VK_NULL_HANDLE;
    if (icount && iext) {
        vkEnumerateInstanceExtensionProperties(NULL, &icount, iext);
        NSMutableArray *names = [NSMutableArray array];
        for (uint32_t i = 0; i < icount; ++i) {
            [names addObject:@(iext[i].extensionName)];
        }
        add_line(s, @"Instance extensions (%u): %@", icount, [names componentsJoinedByString:@", "]);
        free(iext);
    } else {
        add_line(s, @"Instance extensions (0): MoltenVK did not advertise any");
    }

    const char *exts_13[] = {
        VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME,
        VK_KHR_GET_PHYSICAL_DEVICE_PROPERTIES_2_EXTENSION_NAME,
    };
    const char *exts_port[] = { VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME };
    VkApplicationInfo app = {
        .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pApplicationName = "SpartanPort iOS Probe",
        .apiVersion = VK_API_VERSION_1_3,
    };
    VkInstanceCreateInfo ici = {
        .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &app,
        .flags = VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR,
        .enabledExtensionCount = 2,
        .ppEnabledExtensionNames = exts_13,
    };

    VkResult r = vkCreateInstance(&ici, NULL, &instance);
    if (r != VK_SUCCESS) {
        add_line(s, @"vkCreateInstance (1.3 + portability + getPhys2): FAIL (%d)", (int)r);
        ici.enabledExtensionCount = 1;
        ici.ppEnabledExtensionNames = exts_port;
        r = vkCreateInstance(&ici, NULL, &instance);
        add_line(s, @"vkCreateInstance (1.3 + portability): %@ (%d)", r == VK_SUCCESS ? @"PASS" : @"FAIL", (int)r);
    }
    if (r != VK_SUCCESS) {
        app.apiVersion = VK_API_VERSION_1_0;
        ici.flags = 0;
        ici.enabledExtensionCount = 0;
        ici.ppEnabledExtensionNames = NULL;
        r = vkCreateInstance(&ici, NULL, &instance);
        add_line(s, @"vkCreateInstance (1.0 plain): %@ (%d)", r == VK_SUCCESS ? @"PASS" : @"FAIL", (int)r);
        return s;
    }
    add_line(s, @"vkCreateInstance: PASS");

    uint32_t dcount = 0;
    r = vkEnumeratePhysicalDevices(instance, &dcount, NULL);
    add_line(s, @"vkEnumeratePhysicalDevices: %@ (count=%u, vkResult=%d)",
             (r == VK_SUCCESS && dcount > 0) ? @"PASS" : @"FAIL", dcount, (int)r);
    if (r != VK_SUCCESS || dcount == 0) {
        vkDestroyInstance(instance, NULL);
        return s;
    }
    VkPhysicalDevice *devices = calloc(dcount, sizeof(*devices));
    vkEnumeratePhysicalDevices(instance, &dcount, devices);
    VkPhysicalDevice phys = devices[0];
    free(devices);

    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(phys, &props);
    add_line(s, @"GPU: %s (api %u.%u.%u)", props.deviceName,
             VK_VERSION_MAJOR(props.apiVersion), VK_VERSION_MINOR(props.apiVersion),
             VK_VERSION_PATCH(props.apiVersion));

    uint32_t decount = 0;
    vkEnumerateDeviceExtensionProperties(phys, NULL, &decount, NULL);
    VkExtensionProperties *dext = calloc(decount ? decount : 1, sizeof(*dext));
    BOOL hasPortabilitySubset = NO;
    if (dext) {
        vkEnumerateDeviceExtensionProperties(phys, NULL, &decount, dext);
        NSMutableArray *names = [NSMutableArray array];
        for (uint32_t i = 0; i < decount; ++i) {
            if (!strcmp(dext[i].extensionName, VK_KHR_PORTABILITY_SUBSET_EXTENSION_NAME)) hasPortabilitySubset = YES;
            [names addObject:@(dext[i].extensionName)];
        }
        add_line(s, @"Device extensions (%u): %@", decount, [names componentsJoinedByString:@", "]);
        free(dext);
    }

    VkPhysicalDeviceVulkan12Features f12 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
    };
    VkPhysicalDeviceVulkan13Features f13 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
        .pNext = &f12,
    };
    VkPhysicalDeviceFeatures2 f2 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
        .pNext = &f13,
    };
    vkGetPhysicalDeviceFeatures2(phys, &f2);
    add_line(s, @"VK 1.3: synchronization2=%@ dynamicRendering=%@ shaderDemoteToHelperInvocation=%@ maintenance4=%@ inlineUniformBlock=%@",
             f13.synchronization2 ? @"YES" : @"NO",
             f13.dynamicRendering ? @"YES" : @"NO",
             f13.shaderDemoteToHelperInvocation ? @"YES" : @"NO",
             f13.maintenance4 ? @"YES" : @"NO",
             f13.inlineUniformBlock ? @"YES" : @"NO");
    add_line(s, @"VK 1.2: descriptorIndexing=%@ bufferDeviceAddress=%@ hostQueryReset=%@ timelineSemaphore=%@",
             f12.descriptorIndexing ? @"YES" : @"NO",
             f12.bufferDeviceAddress ? @"YES" : @"NO",
             f12.hostQueryReset ? @"YES" : @"NO",
             f12.timelineSemaphore ? @"YES" : @"NO");
    add_line(s, @"VK 1.0: samplerAnisotropy=%@ textureCompressionBC=%@ independentBlend=%@",
             f2.features.samplerAnisotropy ? @"YES" : @"NO",
             f2.features.textureCompressionBC ? @"YES" : @"NO",
             f2.features.independentBlend ? @"YES" : @"NO");

    uint32_t nq = 0;
    vkGetPhysicalDeviceQueueFamilyProperties(phys, &nq, NULL);
    VkQueueFamilyProperties *families = calloc(nq ? nq : 1, sizeof(*families));
    vkGetPhysicalDeviceQueueFamilyProperties(phys, &nq, families);
    uint32_t family = nq;
    for (uint32_t i = 0; i < nq; ++i) {
        if (families[i].queueCount && (families[i].queueFlags & VK_QUEUE_GRAPHICS_BIT)) { family = i; break; }
    }
    free(families);
    if (family == nq) {
        add_line(s, @"Graphics queue: NONE");
        vkDestroyInstance(instance, NULL);
        return s;
    }
    add_line(s, @"Graphics queue family: %u", family);

    const char *dev_exts[2];
    uint32_t dev_ext_count = 0;
    if (hasPortabilitySubset) dev_exts[dev_ext_count++] = VK_KHR_PORTABILITY_SUBSET_EXTENSION_NAME;

    float priority = 1.0f;
    VkDeviceQueueCreateInfo qci = {
        .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = family, .queueCount = 1, .pQueuePriorities = &priority,
    };
    VkDeviceCreateInfo dci = {
        .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .queueCreateInfoCount = 1, .pQueueCreateInfos = &qci,
        .pNext = &f2,
        .enabledExtensionCount = dev_ext_count,
        .ppEnabledExtensionNames = dev_ext_count ? dev_exts : NULL,
    };
    VkDevice device = VK_NULL_HANDLE;
    r = vkCreateDevice(phys, &dci, NULL, &device);
    add_line(s, @"vkCreateDevice: %@ (%d)", r == VK_SUCCESS ? @"PASS" : @"FAIL", (int)r);
    if (r != VK_SUCCESS) {
        vkDestroyInstance(instance, NULL);
        return s;
    }

    VkQueue queue = VK_NULL_HANDLE;
    vkGetDeviceQueue(device, family, 0, &queue);
    VkBufferCreateInfo bci = {
        .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .size = 4096, .usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE,
    };
    VkBuffer buffer = VK_NULL_HANDLE;
    r = vkCreateBuffer(device, &bci, NULL, &buffer);
    if (r != VK_SUCCESS) {
        add_line(s, @"vkCreateBuffer: FAIL (%d)", (int)r);
        vkDestroyDevice(device, NULL); vkDestroyInstance(instance, NULL);
        return s;
    }
    VkMemoryRequirements req;
    vkGetBufferMemoryRequirements(device, buffer, &req);
    VkPhysicalDeviceMemoryProperties mem;
    vkGetPhysicalDeviceMemoryProperties(phys, &mem);
    uint32_t type = mem.memoryTypeCount;
    uint32_t wanted = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    for (uint32_t i = 0; i < mem.memoryTypeCount; ++i) {
        if ((req.memoryTypeBits & (1u << i)) && (mem.memoryTypes[i].propertyFlags & wanted) == wanted) { type = i; break; }
    }
    if (type == mem.memoryTypeCount) {
        add_line(s, @"Coherent host memory: NONE");
        vkDestroyBuffer(device, buffer, NULL); vkDestroyDevice(device, NULL); vkDestroyInstance(instance, NULL);
        return s;
    }
    VkMemoryAllocateInfo mai = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = req.size, .memoryTypeIndex = type,
    };
    VkDeviceMemory allocation = VK_NULL_HANDLE;
    vkAllocateMemory(device, &mai, NULL, &allocation);
    vkBindBufferMemory(device, buffer, allocation, 0);

    VkCommandPoolCreateInfo pci = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .queueFamilyIndex = family };
    VkCommandPool pool = VK_NULL_HANDLE;
    vkCreateCommandPool(device, &pci, NULL, &pool);
    VkCommandBufferAllocateInfo cai = {
        .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = pool, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1,
    };
    VkCommandBuffer cmd = VK_NULL_HANDLE;
    vkAllocateCommandBuffers(device, &cai, &cmd);
    VkCommandBufferBeginInfo begin = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
    vkBeginCommandBuffer(cmd, &begin);
    vkCmdFillBuffer(cmd, buffer, 0, 4096, 0xb100db0e);
    VkMemoryBarrier barrier = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_HOST_READ_BIT,
    };
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &barrier, 0, NULL, 0, NULL);
    vkEndCommandBuffer(cmd);
    VkSubmitInfo submit = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cmd };
    r = vkQueueSubmit(queue, 1, &submit, VK_NULL_HANDLE);
    if (r == VK_SUCCESS) r = vkQueueWaitIdle(queue);
    int ok = (r == VK_SUCCESS);
    if (ok) {
        uint32_t *pixels = NULL;
        r = vkMapMemory(device, allocation, 0, 4096, 0, (void **)&pixels);
        if (r != VK_SUCCESS) ok = 0;
        else {
            for (int i = 0; i < 1024; ++i) { if (pixels[i] != 0xb100db0e) { ok = 0; break; } }
            vkUnmapMemory(device, allocation);
        }
    }
    add_line(s, @"Vulkan command submission + readback: %@ (vkResult=%d)", ok ? @"PASS" : @"FAIL", (int)r);

    vkDestroyCommandPool(device, pool, NULL);
    vkDestroyBuffer(device, buffer, NULL);
    vkFreeMemory(device, allocation, NULL);
    vkDestroyDevice(device, NULL);
    vkDestroyInstance(instance, NULL);
    return s;
}

NSString *runSpartanProbe(void) {
    NSMutableString *out = [NSMutableString string];
    add_line(out, @"=== SpartanPort iOS capability probe v2.1 ===");
    [out appendString:device_info()];
    add_line(out, @"--- JIT allocation ---");
    [out appendString:jit_alloc_probe()];
    add_line(out, @"--- JIT execution ---");
    [out appendString:runJitExecutionTest()];
    add_line(out, @"--- Metal ---");
    [out appendString:metal_probe()];
    add_line(out, @"--- MoltenVK / Vulkan ---");
    [out appendString:vulkan_probe()];

    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (docs) {
        NSString *path = [docs stringByAppendingPathComponent:@"SpartanProbe-report.txt"];
        [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return out;
}

NSString *runJitExecutionTest(void) {
    NSMutableString *out = [NSMutableString string];
    const size_t page = 16384;
    JitWriteProtectFn protect = jit_write_protect();
    void *jit = mmap(NULL, page, PROT_READ | PROT_WRITE | PROT_EXEC,
                     MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (jit == MAP_FAILED) {
        jit = mmap(NULL, page, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT, -1, 0);
        if (jit == MAP_FAILED) {
            add_line(out, @"JIT mmap failed: errno=%d %s", errno, strerror(errno));
            return out;
        }
        add_line(out, @"JIT memory via MAP_JIT");
        if (protect) protect(0);
    } else {
        add_line(out, @"JIT memory via direct RWX");
    }
    uint32_t code[2] = { 0xd2800540u, 0xd65f03c0u }; /* mov x0, #42; ret */
    memcpy(jit, code, sizeof(code));
    if (protect) protect(1);
    int (*fn)(void) = (int (*)(void))jit;
    int value = fn();
    add_line(out, @"JIT execution: %@ (returned %d, expected 42)", value == 42 ? @"PASS" : @"FAIL", value);
    munmap(jit, page);
    return out;
}
