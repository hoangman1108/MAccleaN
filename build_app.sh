#!/usr/bin/env bash
# Builds macclean.app from the scripts in this directory.
# Run once; re-run to rebuild after updating macclean.sh or macclean_server.py.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$SCRIPT_DIR/macclean.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "Building macclean.app..."

# Clean previous build
rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"

# ---------- copy scripts ----------
cp "$SCRIPT_DIR/macclean.sh" "$RESOURCES/"
cp "$SCRIPT_DIR/macclean_server.py" "$RESOURCES/"
cp "$SCRIPT_DIR/logo.svg" "$RESOURCES/"
chmod +x "$RESOURCES/macclean.sh"

# ---------- launcher ----------
# Bake the actual python3 path at build time so Finder launch works
PYTHON3_PATH="$(command -v python3)"

cat > "$MACOS/macclean" << LAUNCHER
#!/bin/bash
PORT=7420
URL="http://localhost:\$PORT"
RESOURCES="\$(cd "\$(dirname "\$0")/../Resources" && pwd)"
LOG="\$HOME/Library/Logs/macclean.log"

# If already running, just open the browser
if lsof -i:"\$PORT" > /dev/null 2>&1; then
  open "\$URL"
  exit 0
fi

PYTHON="${PYTHON3_PATH}"
if [ ! -x "\$PYTHON" ]; then
  osascript -e 'display alert "MAccleaN" message "Python 3 not found at ${PYTHON3_PATH}.\nRe-run ./build_app.sh from Terminal." as critical'
  exit 1
fi

exec "\$PYTHON" "\$RESOURCES/macclean_server.py" "\$RESOURCES/macclean.sh" >> "\$LOG" 2>&1
LAUNCHER
chmod +x "$MACOS/macclean"

# ---------- Info.plist ----------
cat > "$CONTENTS/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>    <string>macclean</string>
  <key>CFBundleIdentifier</key>    <string>vn.moonbase.macclean</string>
  <key>CFBundleName</key>          <string>MAccleaN</string>
  <key>CFBundleDisplayName</key>   <string>MAccleaN</string>
  <key>CFBundleVersion</key>       <string>2.0</string>
  <key>CFBundleShortVersionString</key> <string>2.0</string>
  <key>CFBundlePackageType</key>   <string>APPL</string>
  <key>CFBundleIconFile</key>      <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>moonbase.vn</string>
</dict>
</plist>
PLIST

# ---------- icon (pure Python, no Pillow) ----------
python3 - "$RESOURCES" << 'PYEOF'
import sys, struct, zlib, os, subprocess, tempfile

def make_png(size, bg=(26,127,55), text_color=(255,255,255)):
    """Create a simple rounded-rect PNG with a broom emoji character."""
    pixels = []
    cx, cy = size / 2, size / 2
    r = size * 0.42
    corner = size * 0.18

    for y in range(size):
        row = []
        for x in range(size):
            dx, dy = x - cx, y - cy
            # Rounded rectangle SDF
            qx, qy = abs(dx) - (r - corner), abs(dy) - (r - corner)
            dist = (max(qx, 0)**2 + max(qy, 0)**2)**0.5 + min(max(qx, qy), 0) - corner
            if dist < 0:
                row.extend(bg)
            else:
                row.extend((0, 0, 0))
        pixels.append(bytes([0] + row))  # filter byte

    raw = b''.join(pixels)
    def chunk(t, d):
        c = t + d
        return struct.pack('>I', len(d)) + c + struct.pack('>I', zlib.crc32(c) & 0xffffffff)
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw, 6))
            + chunk(b'IEND', b''))

resources = sys.argv[1]
iconset = tempfile.mkdtemp(suffix='.iconset')

base_png = make_png(1024)
base_path = os.path.join(iconset, 'base.png')
with open(base_path, 'wb') as f:
    f.write(base_png)

sizes = [16, 32, 128, 256, 512]
for s in sizes:
    for scale, suffix in [(1, ''), (2, '@2x')]:
        px = s * scale
        out = os.path.join(iconset, f'icon_{s}x{s}{suffix}.png')
        subprocess.run(['sips', '-z', str(px), str(px), base_path, '--out', out],
                       capture_output=True)

icns = os.path.join(resources, 'AppIcon.icns')
subprocess.run(['iconutil', '-c', 'icns', iconset, '-o', icns], capture_output=True)
print(f"  icon → {icns}")
PYEOF

echo ""
echo "✓  macclean.app built"
echo ""
echo "Install to Applications (optional):"
echo "  cp -r \"$APP\" /Applications/"
echo ""
echo "Or open directly:"
echo "  open \"$APP\""
