#!/bin/bash
# Builds dist/Art Wallpaper.app for Apple silicon and Intel, and a zip of it. Needs only Apple's Command Line Tools.
#   scripts/build-app.sh             build
#   scripts/build-app.sh --install   build, then copy the app to /Applications and open it
#   VERSION=1.2.0 scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

version="${VERSION:-1.0.0}"
app="dist/Art Wallpaper.app"
binaries=()
for arch in arm64 x86_64; do
    echo "Building for ${arch}…"
    # The prefix map keeps the path of this folder, and so the name of whoever builds it, out of the app.
    swift build -c release --product ArtWallpaper --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch" \
        -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xswiftc -gnone
    binaries+=("$(swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch" --show-bin-path)/ArtWallpaper")
done

rm -rf dist
mkdir -p "$app/Contents/MacOS"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/ArtWallpaper"
strip -S -x "$app/Contents/MacOS/ArtWallpaper"
cp -R Resources "$app/Contents/Resources"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
find "$app" -name .DS_Store -delete

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Art Wallpaper</string>
    <key>CFBundleIdentifier</key><string>io.github.amadeurubies.art-wallpaper</string>
    <key>CFBundleExecutable</key><string>ArtWallpaper</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>CFBundleDevelopmentRegion</key><string>en-GB</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.lifestyle</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Ami Rubies. MIT Licence.</string>
</dict></plist>
PLIST

# "-" signs the app for local use. It isn't an Apple developer signature, so downloaded copies need approving once.
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if grep -rqF "$HOME" "$app"; then echo "The app contains your home folder's path; not packaging it." >&2; exit 1; fi

(cd dist && ditto -c -k --norsrc --noextattr --keepParent "Art Wallpaper.app" "Art-Wallpaper-$version.zip")
echo "Built $app and dist/Art-Wallpaper-$version.zip"

if [ "${1:-}" = "--install" ]; then
    target="/Applications/Art Wallpaper.app"
    if [ -e "$target" ] && [ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null)" != "io.github.amadeurubies.art-wallpaper" ]; then
        echo "Applications already has a different app called Art Wallpaper. Move or rename it, then try again." >&2; exit 1
    fi
    # The old version is deleted only once the new one is in place. If anything fails before that, it is put back.
    work="$(mktemp -d "$(dirname "$target")/.art-wallpaper-install.XXXXXX")"
    finish() {
        if [ ! -e "$target" ] && [ -e "$work/old.app" ] && ! mv "$work/old.app" "$target"; then echo "Your earlier copy is in $work." >&2; return; fi
        rm -rf "$work"
    }
    trap finish EXIT
    trap 'exit 1' INT TERM HUP
    ditto "$app" "$work/new.app"
    pkill -f "^$target/Contents/MacOS/ArtWallpaper" || true
    if [ -e "$target" ]; then mv "$target" "$work/old.app"; fi
    mv "$work/new.app" "$target"
    open "$target" || echo "Installed, but it didn't open. Try opening it from Applications." >&2
fi
