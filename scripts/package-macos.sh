#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
build_dir="$project_root/build"
release_dir="$build_dir/release"

if ! xcodebuild -version >/dev/null 2>&1; then
    echo "打包需要完整 Xcode。请选中 Xcode，或通过 DEVELOPER_DIR 指定其 Contents/Developer 目录。" >&2
    exit 1
fi

xcodebuild -project "$project_root/PortLens.xcodeproj" -scheme PortLens \
    -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$build_dir" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build

app="$build_dir/Build/Products/Release/PortLens.app"
plist="$app/Contents/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")"
executable="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$plist")"
if [[ "$(lipo -archs "$app/Contents/MacOS/$executable")" != arm64 ]]; then
    echo "构建产物的架构与 Apple Silicon 发布目标不一致。" >&2
    exit 1
fi
codesign --verify --deep --strict "$app"

mkdir -p "$release_dir"
staging="$(mktemp -d "$release_dir/.portlens.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
mkdir "$staging/content"
ditto "$app" "$staging/content/PortLens.app"
ln -s /Applications "$staging/content/Applications"
cp "$project_root/LICENSE" "$staging/content/LICENSE.txt"

filename="PortLens-$version-arm64.dmg"
hdiutil create -volname "PortLens" -srcfolder "$staging/content" -format UDZO "$staging/$filename"
hdiutil verify "$staging/$filename"
mv -f "$staging/$filename" "$release_dir/$filename"
printf '\n安装包：%s\n' "$release_dir/$filename"
