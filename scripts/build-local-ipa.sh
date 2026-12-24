#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

RUN_TESTS=0
OPEN_FINDER=1
for arg in "$@"; do
  case "$arg" in
    --with-tests) RUN_TESTS=1 ;;
    --no-open) OPEN_FINDER=0 ;;
    *)
      echo "用法: $0 [--with-tests] [--no-open]"
      exit 1
      ;;
  esac
done

echo "==> 检查本地构建工具"
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "[ERR] 未找到 xcodebuild，请先安装 Xcode 并执行："
  echo "      sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "[ERR] 未找到 xcodegen，请先执行：brew install xcodegen"
  exit 1
fi
xcodebuild -version

echo "==> 校验 Wi-Fi OTA 参考帧"
python3 scripts/wifi_ota_reference.py --check

echo "==> 生成 Xcode 工程"
xcodegen generate

if [ "$RUN_TESTS" -eq 1 ]; then
  echo "==> 运行 iOS 模拟器单元测试"
  bash scripts/ci-unit-test.sh
fi

echo "==> 编译 Release (arm64)"
xcodebuild \
  -project NinebotDebug.xcodeproj \
  -scheme NinebotDebug \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP="build/Build/Products/Release-iphoneos/NinebotDebug.app"
test -d "$APP"
xcrun lipo "$APP/NinebotDebug" -verify_arch arm64

VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")"
BUILD="$(plutil -extract CFBundleVersion raw "$APP/Info.plist")"
BRANCH="$(git rev-parse --abbrev-ref HEAD | tr '/' '-')"
SHORT_SHA="$(git rev-parse --short=7 HEAD)"
BUILD_DATE="$(TZ=Asia/Shanghai date +%Y%m%d)"
IPA_NAME="NinebotDebug-${VERSION}-b${BUILD}-${BRANCH}-${BUILD_DATE}-local-${SHORT_SHA}-unsigned.ipa"

echo "==> 打包 IPA (${IPA_NAME})"
rm -rf Payload out
mkdir -p Payload out
ditto "$APP" "Payload/NinebotDebug.app"
zip -X -qry "out/${IPA_NAME}" Payload
unzip -tq "out/${IPA_NAME}"
if unzip -l "out/${IPA_NAME}" | grep -q '__MACOSX'; then
  echo "[ERR] ${IPA_NAME} 包含 __MACOSX"; exit 1
fi
(cd out && shasum -a 256 "${IPA_NAME}" > "${IPA_NAME}.sha256")

echo ""
echo "==> 打包完成！"
ls -lh "out/${IPA_NAME}"
cat "out/${IPA_NAME}.sha256"

if [ "$OPEN_FINDER" -eq 1 ] && command -v open >/dev/null 2>&1; then
  open out
fi
