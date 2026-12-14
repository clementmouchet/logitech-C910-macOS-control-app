#!/bin/sh
set -eu

repo_root=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

if [ "$#" -gt 1 ]; then
    printf 'Usage: %s [arm64|x86_64]\n' "$0" >&2
    exit 2
fi

architecture=${1:-$(uname -m)}
case "$architecture" in
    arm64|x86_64) ;;
    *) printf 'Unsupported architecture: %s\n' "$architecture" >&2; exit 2 ;;
esac

version=${C910_VERSION:-0.1.0}
if ! printf '%s\n' "$version" | LC_ALL=C grep -Exq '[0-9]+\.[0-9]+\.[0-9]+'; then
    printf 'Expected a three-part version, found %s.\n' "$version" >&2
    exit 2
fi

build_dir="$repo_root/build"
if [ "$#" -eq 1 ]; then
    build_dir="$build_dir/$architecture"
fi

scratch_path="$repo_root/.build/$architecture"
sdk_version=$(xcrun --sdk macosx --show-sdk-version)
# AppKit uses the linked SDK version to opt in to the current system appearance.
swift build --configuration release --arch "$architecture" --scratch-path "$scratch_path" \
    -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$sdk_version" \
    --product C910Control
binary_dir=$(swift build --configuration release --arch "$architecture" --scratch-path "$scratch_path" --show-bin-path)

actual_architecture=$(xcrun lipo -archs "$binary_dir/C910Control")
if [ "$actual_architecture" != "$architecture" ]; then
    printf 'Expected %s code, found %s.\n' "$architecture" "$actual_architecture" >&2
    exit 1
fi

app_name='Logitech C910 Control.app'
app_path="$build_dir/$app_name"
mkdir -p "$build_dir"
bundle_stage=$(mktemp -d "$build_dir/.c910-bundle.XXXXXX")
trap 'rm -rf "$bundle_stage"' EXIT
trap 'exit 1' HUP INT TERM
staged_app="$bundle_stage/$app_name"

mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
cp "$binary_dir/C910Control" "$staged_app/Contents/MacOS/C910Control"
cp Resources/AppIcon.icns "$staged_app/Contents/Resources/AppIcon.icns"

cat > "$staged_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key>
    <string>Logitech C910 Control</string>
    <key>CFBundleExecutable</key>
    <string>C910Control</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.clementmouchet.logitech-c910-control</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Logitech C910 Control</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSCameraUsageDescription</key>
    <string>Show the live Logitech C910 feed while you adjust your camera.</string>
</dict>
</plist>
PLIST

plutil -replace CFBundleShortVersionString -string "$version" "$staged_app/Contents/Info.plist"
codesign --sign - --timestamp=none "$staged_app"
codesign --verify --strict "$staged_app"
rm -rf "$app_path"
mv "$staged_app" "$app_path"
printf '%s\n' "$app_path"
