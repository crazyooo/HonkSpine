#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
mkdir -p .build/tmp .build/module-cache
export TMPDIR="$root/.build/tmp"
export CLANG_MODULE_CACHE_PATH="$root/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"

options=(--manifest-cache local)
if [[ "${HONKSPINE_NESTED_BUILD:-0}" == 1 ]]; then
    # The host already isolates the build. SwiftPM cannot nest its manifest sandbox here.
    options+=(--disable-sandbox)
fi
toolbin="$(dirname "$(xcrun --find swiftc)")"
manifest_dir="$toolbin/../lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule"
arch="$(uname -m)"
public="$manifest_dir/$arch-apple-macos.swiftinterface"
private="$manifest_dir/$arch-apple-macos.private.swiftinterface"
# Some CLT upgrades retain a Swift 5 private interface alongside the Swift 6 dylib.
if [[ -f "$private" && -f "$public" ]] && grep -q 'enum SwiftVersion' "$private" && grep -q 'enum SwiftLanguageMode' "$public"; then
    module="$CLANG_MODULE_CACHE_PATH/PackageDescription.swiftmodule"
    xcrun swiftc -frontend -compile-module-from-interface "$public" -module-name PackageDescription \
        -o "$module" -sdk "$(xcrun --show-sdk-path)" -target "$arch-apple-macosx14.0"
    options+=(-Xbuild-tools-swiftc -Xfrontend -Xbuild-tools-swiftc "-swift-module-file=PackageDescription=$module")
fi

if [[ "${1:-}" == --test ]]; then
    # Native SwiftPM can run Swift Testing with only Command Line Tools installed.
    macro="$toolbin/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
    test_options=(--disable-xctest --build-system native)
    frameworks="$toolbin/../../Library/Developer/Frameworks"
    if [[ -d "$frameworks/Testing.framework" ]]; then
        test_options+=(-Xswiftc -F -Xswiftc "$frameworks" -Xlinker -F -Xlinker "$frameworks"
                       -Xlinker -rpath -Xlinker "$frameworks")
    fi
    if [[ -f "$macro" ]]; then test_options+=(-Xswiftc -load-plugin-library -Xswiftc "$macro"); fi
    exec swift test "${options[@]}" "${test_options[@]}"
fi

output=dist
if [[ "$#" == 2 && "$1" == --output && -n "$2" ]]; then
    output="$2"
elif [[ "$#" != 0 ]]; then
    echo "Usage: $0 [--test | --output DIRECTORY]" >&2
    exit 64
fi
mkdir -p "$output"
output="$(cd "$output" && pwd -P)"
target="$output/HonkSpine.app"
stage_base="$root/.build/tmp"
if [[ "$(stat -f %d "$stage_base")" != "$(stat -f %d "$output")" ]]; then
    stage_base="$output"
fi
swift build -c release --build-system native -debug-info-format none "${options[@]}" --product HonkSpine
bin="$(swift build -c release --build-system native -debug-info-format none "${options[@]}" --show-bin-path)/HonkSpine"
stage="$(mktemp -d "$stage_base/.package.XXXXXXXX")"
bundle="$stage/HonkSpine.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$bin" "$contents/MacOS/HonkSpine"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HonkSpine</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>com.honkspine.desktop</string>
<key>CFBundleName</key><string>HonkSpine</string>
<key>CFBundleDisplayName</key><string>大鹅督察</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4.0</string>
<key>CFBundleVersion</key><string>4</string>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>com.honkspine.desktop.invitation</string>
<key>CFBundleURLSchemes</key><array><string>honkspine</string></array>
<key>CFBundleTypeRole</key><string>Viewer</string>
</dict></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSCameraUsageDescription</key><string>大鹅使用摄像头在本机判断坐姿，画面仅在内存中处理。</string>
</dict></plist>
PLIST
plutil -lint "$contents/Info.plist"
asset_status=0
python3 scripts/generate-assets.py "$contents/Resources" "$stage" || asset_status=$?
if [[ "$asset_status" != 0 && "$asset_status" != 2 ]]; then exit "$asset_status"; fi
install -m 644 server/web/goose.png "$contents/Resources/goose.png"
swift scripts/prepare-mascot.swift "$contents/Resources"
if command -v sips >/dev/null && command -v iconutil >/dev/null; then
    iconset="$stage/AppIcon.iconset"
    mkdir -p "$iconset"
    for px in 16 32 128 256 512; do
        sips -z "$px" "$px" "$contents/Resources/pet-icon.png" --out "$iconset/icon_${px}x${px}.png" >/dev/null
        px2=$((px * 2))
        sips -z "$px2" "$px2" "$contents/Resources/pet-icon.png" --out "$iconset/icon_${px}x${px}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$contents/Resources/AppIcon.icns"
fi
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
if [[ "$asset_status" != 0 && -d "$target/Contents/Resources/praise" ]]; then
    echo "语音资源缺失，原有 $target 已保留。本次预览包位于 $bundle" >&2
    exit "$asset_status"
fi
if [[ -e "$target" ]]; then
    # Same-volume atomic swap via macOS renamex_np(RENAME_SWAP): zero window without a valid app bundle.
    python3 - "$bundle" "$target" <<'PY'
import ctypes, sys
libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
RENAME_SWAP = 0x00000002
rc = libc.renamex_np(sys.argv[1].encode(), sys.argv[2].encode(), ctypes.c_uint(RENAME_SWAP))
if rc != 0:
    raise SystemExit(f"renamex_np swap failed with errno={ctypes.get_errno()}")
PY
    if codesign --verify --strict "$target"; then
        # Keep the previous build in the ignored stage directory for recovery.
        echo "上一版已保留在 $bundle"
    else
        # Swap back atomically if post-swap verify ever fails.
        python3 - "$bundle" "$target" <<'PY'
import ctypes, sys
libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
libc.renamex_np(sys.argv[1].encode(), sys.argv[2].encode(), ctypes.c_uint(0x00000002))
PY
        echo "发布包验签失败，已原子回滚原有 $target。" >&2
        exit 1
    fi
else
    mv "$bundle" "$target"
    codesign --verify --strict "$target"
fi
if [[ "$asset_status" != 0 ]]; then
    echo "$target 已签名，可预览桌宠与音效。缺少默认语音，完整打包验收失败。" >&2
    exit "$asset_status"
fi
echo "已构建并签名 $target"
