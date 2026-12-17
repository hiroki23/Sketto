#!/bin/sh
set -eu

app=build/Sketto.app
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
arch=$(lipo -archs "$app/Contents/MacOS/Sketto")
output="build/Sketto-$version-$arch.dmg"
stage=$(mktemp -d build/dmg.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT

codesign --verify --strict "$app"
ditto --norsrc --noextattr "$app" "$stage/Sketto.app"
codesign --verify --strict "$stage/Sketto.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Sketto -srcfolder "$stage" -fs HFS+ -format UDZO "$output"
hdiutil verify -quiet "$output"
shasum -a 256 "$output"
