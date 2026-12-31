import SwiftUI
import UIKit

@main
struct SpartanProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var report = "检测中…"
    @State private var jitResult = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("此 App 只检测设备能力，不运行游戏。请把结果发回给开发者。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Text(report)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)

                    if !jitResult.isEmpty {
                        Divider()
                        Text(jitResult)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 10) {
                        Button("重新检测") { report = runSpartanProbe() }
                            .buttonStyle(.borderedProminent)
                        Button("JIT 执行测试") { jitResult = runJitExecutionTest() }
                            .buttonStyle(.bordered)
                    }
                    Button("分享报告") { shareReport() }
                        .buttonStyle(.bordered)
                }
                .padding()
            }
            .navigationTitle("SpartanPort iOS Probe")
        }
        .onAppear {
            report = runSpartanProbe()
        }
    }

    private func shareReport() {
        let text = report + "\n" + jitResult
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }
}
