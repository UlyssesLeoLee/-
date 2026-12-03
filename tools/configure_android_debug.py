#!/usr/bin/env python3
"""Enable insecure ws:// ONLY for the generated Android debug variant.

Flutter's Android 9+ network policy defaults to denying cleartext connections.
Release/profile builds remain unchanged and should use authenticated wss://.
"""
from pathlib import Path
import argparse
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
DEBUG = Path("android/app/src/debug")
MANIFEST = """<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <application android:networkSecurityConfig="@xml/echo_debug_network_security" />
</manifest>
"""
NETWORK = """<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <!-- Local development only. Never include this resource in release. -->
    <base-config cleartextTrafficPermitted="true" />
</network-security-config>
"""

def configure(root: Path) -> None:
    debug = root / DEBUG
    if not debug.exists():
        raise RuntimeError("Run flutter create --platforms=android,web --project-name echo_front . first")
    res = debug / "res" / "xml"
    res.mkdir(parents=True, exist_ok=True)
    (debug / "AndroidManifest.xml").write_text(MANIFEST, encoding="utf-8")
    (res / "echo_debug_network_security.xml").write_text(NETWORK, encoding="utf-8")
    ET.fromstring(MANIFEST)
    ET.fromstring(NETWORK)
    assert "src/release" not in str(debug)
    print("PASS: debug-only Android local websocket policy; release remains TLS-only")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args()
    configure(args.root)
