#!/bin/sh
set -eu

app=build/Sketto.app
# The download page links to this name in the latest release, so it never changes.
output=build/Sketto.dmg
stage=$(mktemp -d build/dmg.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT

codesign --verify --strict "$app"
ditto --norsrc --noextattr "$app" "$stage/Sketto.app"
codesign --verify --strict "$stage/Sketto.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Sketto -srcfolder "$stage" -fs HFS+ -format UDZO "$output"
hdiutil verify -quiet "$output"
shasum -a 256 "$output"
