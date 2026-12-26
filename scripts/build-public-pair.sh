#!/bin/bash
# Build both public variants locally without touching the active Xcode project.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-"$PWD/build/unsigned"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
scratch=$(mktemp -d "$out/.two-ipa.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
packages=()
for edition in regular shop; do
  spec=project.yml
  suffix=''
  if [[ "$edition" == shop ]]; then spec=project-shop.yml; suffix=-shop; fi
  dest="$scratch/$edition"
  mkdir -p "$dest/ios" "$dest/Payload"
  cp -R Sources Resources Widget Tests "$dest/ios/"
  cp "$spec" "$dest/ios/project.yml"
  if grep -q NTM_LOCAL "$spec"; then echo "Local-only configuration" >&2; exit 1; fi
  (
    cd "$dest/ios"
    xcodegen generate
    xcodebuild -jobs 3 -project NinebotDebug.xcodeproj -scheme NinebotDebug -configuration Release -destination "generic/platform=iOS" -derivedDataPath "$dest/release" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
  )
  app="$dest/release/Build/Products/Release-iphoneos/NinebotDebug.app"
  info="$app/Info.plist"
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")
  build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info")
  id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")
  [[ "$version" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]]
  if [[ "$edition" == shop ]]; then
    if [[ "$version" != "$regular_version" || "$build" != "$regular_build" ]]; then
      echo "版本不一致，常规版 $regular_version ($regular_build)，商店版 $version ($build)。已停止输出。" >&2
      exit 1
    fi
    [[ "$id" == com.reawork.tftpatcher.shop ]]
    test -f "$app/PlugIns/TransferWidget.appex/TransferWidget"
    test -f "$app/Market/index.json"
    test -f "$app/ThemePreview/vm.js"
  else
    regular_version="$version"
    regular_build="$build"
    [[ "$id" == com.reawork.tftpatcher ]]
    test ! -e "$app/Market"
    test ! -e "$app/PlugIns/TransferWidget.appex"
  fi
  diff -qr -x .DS_Store Resources/Firmware "$app/Firmware"
  name="NinebotDebug-iOS-$version-build$build$suffix-unsigned.ipa"
  [[ ! -e "$out/$name" && ! -L "$out/$name" ]] || { echo "已有 $name，未覆盖" >&2; exit 1; }
  ditto --norsrc "$app" "$dest/Payload/NinebotDebug.app"
  (cd "$dest" && COPYFILE_DISABLE=1 /usr/bin/zip -q -X -r "$scratch/$name" Payload)
  unzip -tq "$scratch/$name"
  packages+=("$name")
done
(cd "$scratch" && shasum -a 256 "${packages[@]}")
for name in "${packages[@]}"; do
  mv -n "$scratch/$name" "$out/$name"
  test ! -e "$scratch/$name" || { echo "已有 $name，未覆盖" >&2; exit 1; }
done
