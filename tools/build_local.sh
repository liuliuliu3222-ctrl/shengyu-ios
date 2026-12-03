#!/bin/bash
# 声域 iOS 一键本地打包脚本（在 Mac + Xcode 15+ 上运行；iOS 26 需 Xcode 26/27）
# 用法：  cd 到工程目录，执行  bash tools/build_local.sh
# 产出：  工程根目录下的 ShengYu-v<版本号>.ipa （未签名 ad-hoc）
set -euo pipefail

cd "$(dirname "$0")/.."
echo "===== 声域 iOS 本地打包 ====="

# 1. 确认 Xcode
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "错误：未找到 xcodebuild，请先安装 Xcode（App Store 或 developer.apple.com）"; exit 1
fi
echo "--- Xcode 版本 ---"
xcodebuild -version

# 2. 选择 Xcode 27（若存在），否则用默认（需支持 iOS 26 SDK）
if [ -d "/Applications/Xcode-27.app" ];  then sudo xcode-select -s /Applications/Xcode-27.app
elif [ -d "/Applications/Xcode_27.1.app" ]; then sudo xcode-select -s /Applications/Xcode_27.1.app
elif [ -d "/Applications/Xcode.app" ]; then sudo xcode-select -s /Applications/Xcode.app
fi
echo "当前 Xcode: $(xcode-select -p)"

# 3. 校验 SDK（iOS 26 需 iOS 26+ SDK）
echo "--- 可用 SDK ---"
xcodebuild -showsdks | grep -i ios || true

# 4. 重新生成工程，保证与 Swift 文件同步
echo "--- 生成工程 ---"
python3 tools/gen_project.py

# 5. 生成共享 scheme（工程缺少它）
echo "--- 生成 scheme ---"
python3 tools/make_scheme.py

# 6. 构建 Release iphoneos（ad-hoc 无签名，导出后自签）
echo "--- 构建 iphoneos ---"
xcodebuild -project ShengYu.xcodeproj \
  -scheme ShengYu \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DD \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  build

# 7. 打包 IPA
APP="build/DD/Build/Products/Release-iphoneos/ShengYu.app"
if [ ! -d "$APP" ]; then echo "错误：未找到构建产物 $APP"; exit 1; fi
VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
MIN=$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP/Info.plist")
NAME="ShengYu-v${VER}.ipa"
echo "--- 打包 $NAME (最低系统 $MIN) ---"
rm -rf Payload && mkdir -p Payload
cp -R "$APP" Payload/
zip -qry "$NAME" Payload
rm -rf Payload
echo ""
echo "===== 完成：$PWD/$NAME ====="
shasum -a 256 "$NAME"
echo "该 IPA 未签名，请用 AltStore / Sideloadly / 轻松签自签后安装。"
