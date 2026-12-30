#!/usr/bin/env python3
"""Push ios_port to GitHub, wait for the macOS Actions build, and download SpartanProbe.ipa.

Usage:
    GITHUB_TOKEN=ghp_xxx python3 ci_fetch_ipa.py --owner YOUR_GITHUB_USERNAME

The token is only used in memory (git http.extraheader), never written to .git/config or disk.
Requires: git, Python 3.9+.
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

API = "https://api.github.com"
ROOT = Path(__file__).resolve().parent


def api(method, path, token, payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        API + path,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "User-Agent": "spartanport-ios-probe",
            "X-GitHub-Api-Version": "2022-11-28",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        raw = resp.read()
        return json.loads(raw) if raw else {}


def run(cmd, cwd=ROOT, env=None):
    print("+", " ".join(cmd[:4]), flush=True)
    subprocess.run(cmd, cwd=cwd, env=env, check=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--owner", required=True, help="Your GitHub username")
    ap.add_argument("--repo", default="spartanport-ios-probe", help="Repository name")
    ap.add_argument("--token", default=os.environ.get("GITHUB_TOKEN"), help="PAT with repo / workflow scope")
    ap.add_argument("--timeout", type=int, default=900, help="Seconds to wait for Actions")
    args = ap.parse_args()

    if not args.token:
        sys.exit("ERROR: pass --token or set GITHUB_TOKEN")

    owner, repo, token = args.owner, args.repo, args.token
    repo_path = f"/repos/{owner}/{repo}"

    try:
        api("GET", repo_path, token)
        print(f"==> Repository exists: https://github.com/{owner}/{repo}")
    except urllib.error.HTTPError as e:
        if e.code != 404:
            raise
        print(f"==> Creating repository {owner}/{repo} ...")
        api("POST", "/user/repos", token, {
            "name": repo,
            "private": False,
            "description": "SpartanPort iOS capability probe (JIT + MoltenVK)",
            "auto_init": False,
        })

    git_env = os.environ.copy()
    git_env["GIT_TERMINAL_PROMPT"] = "0"
    auth = base64.b64encode(f"x-access-token:{token}".encode()).decode()
    extra = f"http.extraheader=AUTHORIZATION: basic {auth}"
    remote = f"https://github.com/{owner}/{repo}.git"

    if not (ROOT / ".git").exists():
        run(["git", "init", "-b", "main"], env=git_env)
    has_remote = subprocess.run(["git", "remote", "get-url", "origin"], cwd=ROOT, capture_output=True).returncode == 0
    if has_remote:
        run(["git", "remote", "set-url", "origin", remote], env=git_env)
    else:
        run(["git", "remote", "add", "origin", remote], env=git_env)

    run(["git", "add", "-A", ":!.idea", ":!__pycache__", ":!*.ipa"], env=git_env)
    subprocess.run(["git", "-c", "user.name=Probe", "-c", "user.email=probe@local",
                    "commit", "-m", "Add iOS JIT/MoltenVK probe and Actions build"],
                   cwd=ROOT, env=git_env, check=False)
    print("==> Pushing to GitHub ...")
    run(["git", "-c", extra, "push", "-u", "origin", "HEAD:main"], env=git_env)
    print("==> Actions: https://github.com/%s/%s/actions" % (owner, repo))

    deadline = time.time() + args.timeout
    run_id = None
    while time.time() < deadline:
        runs = api("GET", f"{repo_path}/actions/runs?per_page=5", token).get("workflow_runs", [])
        if runs:
            run_id = runs[0]["id"]
            status = runs[0]["status"]
            conclusion = runs[0]["conclusion"]
            print(f"    run {run_id}: {status} {conclusion or ''}", flush=True)
            if status == "completed":
                if conclusion != "success":
                    sys.exit(f"ERROR: build failed (conclusion={conclusion}). Check Actions logs at "
                             f"https://github.com/{owner}/{repo}/actions/runs/{run_id}")
                break
        time.sleep(15)
    else:
        sys.exit("ERROR: timed out waiting for Actions")

    artifacts = api("GET", f"{repo_path}/actions/runs/{run_id}/artifacts", token).get("artifacts", [])
    target = next((a for a in artifacts if a["name"] == "SpartanProbe-IPA"), None)
    if not target:
        sys.exit("ERROR: SpartanProbe-IPA artifact not found")

    print("==> Downloading IPA artifact ...")
    req = urllib.request.Request(target["archive_download_url"], headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        blob = resp.read()
    zip_path = ROOT.parent / "SpartanProbe-IPA.zip"
    zip_path.write_bytes(blob)

    ipa_path = ROOT.parent / "SpartanProbe.ipa"
    with zipfile.ZipFile(zip_path) as z:
        names = [n for n in z.namelist() if n.endswith(".ipa")]
        if not names:
            sys.exit("ERROR: no .ipa inside artifact: " + ", ".join(z.namelist()))
        ipa_path.write_bytes(z.read(names[0]))
    print(f"==> SUCCESS: {ipa_path} ({ipa_path.stat().st_size / 1e6:.2f} MB)")
    print("==> Next: transfer to iPhone, install in LiveContainer, enable Launch with JIT")


if __name__ == "__main__":
    main()
