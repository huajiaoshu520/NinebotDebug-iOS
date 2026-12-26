#!/bin/bash
# Build both public variants locally without touching the active Xcode project.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-"$PWD/build/unsigned"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
scratch=$(mktemp -d "$out/.two-ipa.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT

# Market8 firmware stays separate from the shared Firmware catalog.
verify_market8() (
  cd "$1"
  test "$(find . -type f ! -name .DS_Store | wc -l)" -eq 3
  test "$(stat -f '%z' MMAX2_110P_TFT_v2.5.17_M3_95C_ref_card_toggle_Market8_QEMU.bin)" -eq 4034344
  test "$(stat -f '%z' MMAX2_110P_TFT_v2.6.2_card_toggle_Market8_QEMU.bin)" -eq 3998064
  shasum -a 256 -c - <<'SHA256'
473c11c1a72d9a28f8d7a6a023ad559b02eed8c352b162dca37e7d5d7da84ec9  MMAX2_110P_TFT_v2.5.17_M3_95C_ref_card_toggle_Market8_QEMU.bin
f0291d489447f7ff115bef53527904b6b093d4ce4ce1b03c17230b61918da0bc  MMAX2_110P_TFT_v2.6.2_card_toggle_Market8_QEMU.bin
c445f66e15fe0823146e03a1eed9c65522566da62d208f71bcbfc9af04ff8422  NOTICE-MiOSFlasher-MIT.txt
SHA256
)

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
    verify_market8 "$app/Market8"
  else
    regular_version="$version"
    regular_build="$build"
    [[ "$id" == com.reawork.tftpatcher ]]
    test ! -e "$app/Market"
    test ! -e "$app/Market8"
    test ! -e "$app/PlugIns/TransferWidget.appex"
  fi
  test -z "$(find "$app" -type f \( -iname '*Market8*.bin' -o -name NOTICE-MiOSFlasher-MIT.txt \) ! -path "$app/Market8/*" -print -quit)"
  test "$(find "$app/Firmware" -type f ! -name .DS_Store | wc -l)" -eq 35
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
