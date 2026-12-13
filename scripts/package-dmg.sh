#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    printf 'Usage: %s arm64|x86_64\n' "$0" >&2
    exit 2
fi

architecture=$1
case "$architecture" in
    arm64) volume_name='Logitech C910 Control (Apple Silicon)' ;;
    x86_64) volume_name='Logitech C910 Control (Intel)' ;;
    *) printf 'Unsupported architecture: %s\n' "$architecture" >&2; exit 2 ;;
esac

repo_root=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
app_name='Logitech C910 Control.app'
app_path="$repo_root/build/$architecture/$app_name"
distribution_dir="$repo_root/build/distribution"
output="$distribution_dir/Logitech-C910-Control-$architecture.dmg"

"$repo_root/scripts/build-app.sh" "$architecture"

mkdir -p "$distribution_dir"
work_dir=$(mktemp -d "$distribution_dir/.c910-dmg.XXXXXX")
image_root="$work_dir/stage"
mount_point="$work_dir/mount"
image="$work_dir/installer.dmg"
mounted=false

cleanup() {
    if "$mounted"; then
        hdiutil detach -quiet "$mount_point" || hdiutil detach -force -quiet "$mount_point" || return
    fi
    rm -rf "$work_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir "$image_root" "$mount_point"
ditto "$app_path" "$image_root/$app_name"
ln -s /Applications "$image_root/Applications"

hdiutil create -srcfolder "$image_root" -volname "$volume_name" -fs HFS+ -format UDZO "$image"
hdiutil verify "$image"
hdiutil attach -readonly -nobrowse -noverify -mountpoint "$mount_point" "$image"
mounted=true

mounted_app="$mount_point/$app_name"
plist="$mounted_app/Contents/Info.plist"
executable="$mounted_app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
actual_architecture=$(xcrun lipo -archs "$executable")
minimum_os=$(plutil -extract LSMinimumSystemVersion raw "$plist")
binary_minimum_os=$(xcrun vtool -arch "$architecture" -show-build "$executable" | awk '$1 == "minos" {print $2}')

if [ "$actual_architecture" != "$architecture" ] ||
    [ "$minimum_os" != '15.0' ] || [ "$binary_minimum_os" != "$minimum_os" ]; then
    printf 'Unexpected app in disk image: architecture %s, bundle minimum %s, binary minimum %s.\n' \
        "$actual_architecture" "$minimum_os" "$binary_minimum_os" >&2
    exit 1
fi
test "$(readlink "$mount_point/Applications")" = /Applications
codesign --verify --strict "$mounted_app"
hdiutil detach -quiet "$mount_point"
mounted=false

mv -f "$image" "$output"
printf '%s\n' "$output"
