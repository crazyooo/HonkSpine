"""Check the three shipping version strings before building or publishing."""
import json
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


version = json.loads(read("windows/package.json"))["version"]
lock = json.loads(read("windows/package-lock.json"))
plist = read("scripts/build-app.sh").split("<<'PLIST'\n", 1)[1].split("\nPLIST", 1)[0]
versions = {
    "Windows": version,
    "dependency lock": lock["version"],
    "package lock": lock["packages"][""]["version"],
    "macOS": plistlib.loads(plist.encode())["CFBundleShortVersionString"],
    "download links": re.search(r"const version = '([^']+)';", read("server/web/main.js"))[1],
    "website CSS": re.search(r'/styles\.css\?v=([\d.]+)"', read("server/web/index.html"))[1],
    "website JS": re.search(r'/main\.js\?v=([\d.]+)"', read("server/web/index.html"))[1],
}
if len(sys.argv) > 1:
    versions["release"] = sys.argv[1].removeprefix("v")
if not re.fullmatch(r"\d+\.\d+\.\d+", version) or len(set(versions.values())) != 1:
    sys.exit(f"Version mismatch: {versions}")
tag = f"v{version}"
for path in ("README.md", f"docs/{tag}.md"):
    doc = read(path)
    for filename in (f"HonkSpine-{tag}-macOS-arm64.zip", f"HonkSpine-Setup-{version}-x64.exe",
                     f"HonkSpine-Portable-{version}-x64.exe", f"HonkSpine-MediaKit-{tag}.zip", "SHA256SUMS.txt"):
        if f"https://github.com/crazyooo/HonkSpine/releases/download/{tag}/{filename}" not in doc:
            sys.exit(f"Missing current download in {path}: {filename}")
print(f"HonkSpine v{version} · macOS, Windows, release notes and download links agree")
