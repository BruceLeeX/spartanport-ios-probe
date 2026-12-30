#!/usr/bin/env python3
"""Serve SpartanProbe.ipa over LAN so iPhone Safari can download it.

Run after ci_fetch_ipa.py, then on iPhone open the printed URL in Safari,
tap the download, and share the IPA file into LiveContainer.
"""
import http.server
import socket
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
IPA = ROOT / "SpartanProbe.ipa"


def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("8.8.8.8", 80))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def end_headers(self):
        self.send_header("Content-Type", "application/octet-stream")
        super().end_headers()


if __name__ == "__main__":
    if not IPA.exists():
        sys.exit(f"ERROR: {IPA} not found. Run ci_fetch_ipa.py first.")
    ip = lan_ip()
    port = 8765
    print(f"On iPhone (same Wi-Fi), open: http://{ip}:{port}/SpartanProbe.ipa")
    print("Press Ctrl+C to stop.")
    http.server.ThreadingHTTPServer((ip, port), Handler).serve_forever()
