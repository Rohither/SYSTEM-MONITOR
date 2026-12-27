#!/bin/zsh
set -euo pipefail

PROJECT_DIR="/Users/ram/.gemini/antigravity/scratch/SysPulse"
APP_DIR="${PROJECT_DIR}/dist/SYSTEM MONITOR.app"
ICONSET_DIR="${PROJECT_DIR}/build/AppIcon.iconset"
ICON_PNG="${PROJECT_DIR}/build/AppIcon-1024.png"

cd "${PROJECT_DIR}"

echo "1/4 Building SYSTEM MONITOR (Universal arm64 + x86_64 release)..."
swift build -c release --disable-sandbox --arch arm64 --arch x86_64

echo "2/4 Generating macOS Liquid Glass AppIcon..."
rm -rf "${ICONSET_DIR}"
mkdir -p "${ICONSET_DIR}" "${PROJECT_DIR}/build"
swift "${PROJECT_DIR}/scripts/generate_icon.swift" "${ICON_PNG}"

for sz in 16 32 128 256 512; do
    sips -z ${sz} ${sz} "${ICON_PNG}" --out "${ICONSET_DIR}/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z ${sz2} ${sz2} "${ICON_PNG}" --out "${ICONSET_DIR}/icon_${sz}x${sz}@2x.png" >/dev/null
done
python3 - "${ICONSET_DIR}" "${PROJECT_DIR}/build/AppIcon.icns" <<'PY'
import os, struct, sys

iconset, out_path = sys.argv[1], sys.argv[2]
mapping = [
    (b"icp4", "icon_16x16.png"),
    (b"ic11", "icon_16x16@2x.png"),
    (b"icp5", "icon_32x32.png"),
    (b"ic12", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"),
    (b"ic13", "icon_128x128@2x.png"),
    (b"ic08", "icon_256x256.png"),
    (b"ic14", "icon_256x256@2x.png"),
    (b"ic09", "icon_512x512.png"),
    (b"ic10", "icon_512x512@2x.png"),
]
chunks = bytearray()
for ostype, filename in mapping:
    with open(os.path.join(iconset, filename), "rb") as f:
        data = f.read()
    chunks.extend(ostype)
    chunks.extend(struct.pack(">I", len(data) + 8))
    chunks.extend(data)

with open(out_path, "wb") as f:
    f.write(b"icns")
    f.write(struct.pack(">I", len(chunks) + 8))
    f.write(chunks)
print(f"Wrote ICNS: {out_path} ({len(chunks) + 8} bytes)")
PY

echo "3/4 Assembling SYSTEM MONITOR.app bundle..."
rm -rf "${PROJECT_DIR}/dist/SysPulse.app" "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"
cp "${PROJECT_DIR}/.build/apple/Products/Release/SysPulse" "${APP_DIR}/Contents/MacOS/SysPulse"
chmod +x "${APP_DIR}/Contents/MacOS/SysPulse"
cp "${PROJECT_DIR}/Resources/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${PROJECT_DIR}/build/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"

echo "4/4 Ad-hoc code signing SYSTEM MONITOR.app..."
codesign --force --deep --sign - "${APP_DIR}"

echo "Done! App bundle created at: ${APP_DIR}"
