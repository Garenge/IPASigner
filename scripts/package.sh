#!/usr/bin/env bash
set -euo pipefail

# IPASigner 本地分发打包脚本（Universal Binary + Developer ID 签名 + 可选 Apple 公证 + DMG/ZIP）
#
# 用法示例：
#   1. 仅本地 Developer ID 签名打包（跳过公证）：
#      ./scripts/package.sh --version 1.0.0
#   2. 签名 + Apple 公证 + 生成 DMG/ZIP：
#      ./scripts/package.sh --version 1.0.0 --notary-profile "notary-profile"
#
# 打包完成并本地验证通过后，再执行 ./scripts/publish-release.sh --version 1.0.0 上传到 GitHub Release。
#
# 首次配置公证凭证（仅需一次）：
#   xcrun notarytool store-credentials "notary-profile" \
#     --apple-id "<你的 Apple ID>" \
#     --team-id "<你的 Team ID>" \
#     --password "<App 专用密码>"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="IPASigner"
BUNDLE_ID="com.garenge.IPASigner"
OUTPUT_DIR="$ROOT_DIR/build-signed"

VERSION=""
BUILD_NUMBER=""
SIGN_IDENTITY="${DEVELOPER_ID_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
SKIP_TESTS=false

usage() {
    cat <<EOF
用法: $0 --version <版本号> [选项]

必需参数:
  --version <x.y.z>           发布版本号（例如 1.0.0，用于安装包文件名与 App 版本号）

可选参数:
  --build <n>                 CFBundleVersion 构建号（默认使用当前时间戳 YYYYMMDDHHMM）
  --identity "<证书名>"       Developer ID Application 签名身份（默认自动从钥匙串识别）
  --notary-profile <名称>     notarytool 钥匙串 profile 名称（提供后自动公证并装订票据）
  --skip-tests                跳过打包前的 swift test 检查
  -h, --help                  显示帮助
EOF
}

log() {
    printf "\n\033[1;34m==>\033[0m %s\n" "$1"
}

err() {
    printf "\033[1;31m错误:\033[0m %s\n" "$1" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            VERSION="${2:-}"
            shift 2
            ;;
        --build)
            BUILD_NUMBER="${2:-}"
            shift 2
            ;;
        --identity)
            SIGN_IDENTITY="${2:-}"
            shift 2
            ;;
        --notary-profile)
            NOTARY_PROFILE="${2:-}"
            shift 2
            ;;
        --skip-tests)
            SKIP_TESTS=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            err "未知参数: $1（使用 --help 查看用法）"
            ;;
    esac
done

[[ -n "$VERSION" ]] || err "请通过 --version 指定版本号，例如: --version 1.0.0"
VERSION="${VERSION#v}"
TAG="v${VERSION}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"

if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
fi
[[ -n "$SIGN_IDENTITY" ]] || err "钥匙串中未找到 Developer ID Application 证书，请先在 Xcode 下载或通过 --identity 指定。"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/IPASigner-Package-XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

cd "$ROOT_DIR"

if [[ "$SKIP_TESTS" == false ]]; then
    log "运行单元测试 (swift test)..."
    swift test
fi

log "清理过时的打包产物目录: $OUTPUT_DIR"
rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

log "编译 Release 通用二进制 (arm64 + x86_64) — 版本 ${VERSION} (${BUILD_NUMBER})"
swift build -c release --arch arm64 --arch x86_64

BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
[[ -f "$BIN_PATH" ]] || err "未找到编译产物: $BIN_PATH"
lipo -info "$BIN_PATH"

STAGED_APP="$WORK_DIR/${APP_NAME}.app"
CONTENTS="$STAGED_APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BIN_PATH" "$CONTENTS/MacOS/$APP_NAME"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi

cat > "$CONTENTS/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

log "使用 Developer ID Application 签名应用: $SIGN_IDENTITY"
if [[ -d "$CONTENTS/Frameworks" ]]; then
    find "$CONTENTS/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0 | \
    while IFS= read -r -d '' item; do
        codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$item"
    done
fi
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGED_APP"

log "校验应用签名完整性..."
codesign --verify --deep --strict --verbose=2 "$STAGED_APP"

ZIP_PATH="$OUTPUT_DIR/${APP_NAME}-${TAG}.zip"
DMG_PATH="$OUTPUT_DIR/${APP_NAME}-${TAG}.dmg"

if [[ -n "$NOTARY_PROFILE" ]]; then
    log "提交 App 到 Apple 公证服务 (profile: $NOTARY_PROFILE)..."
    NOTARY_ZIP="$WORK_DIR/${APP_NAME}-notary.zip"
    ditto -c -k --keepParent "$STAGED_APP" "$NOTARY_ZIP"
    xcrun notarytool submit "$NOTARY_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait

    log "装订公证票据到 ${APP_NAME}.app..."
    xcrun stapler staple "$STAGED_APP"
    xcrun stapler validate "$STAGED_APP"
    spctl --assess --type execute --verbose=2 "$STAGED_APP"
else
    log "未指定 --notary-profile，跳过 Apple 公证（仅使用 Developer ID 签名）。"
fi

log "打包 ZIP 归档: $ZIP_PATH"
ditto -c -k --keepParent "$STAGED_APP" "$ZIP_PATH"

log "制作 DMG 安装镜像: $DMG_PATH"
DMG_STAGE="$WORK_DIR/dmg-stage"
mkdir -p "$DMG_STAGE"
ditto "$STAGED_APP" "$DMG_STAGE/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create \
    -volname "${APP_NAME} ${TAG}" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"

if [[ -n "$NOTARY_PROFILE" ]]; then
    log "提交 DMG 到 Apple 公证服务并装订票据..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
fi

log "生成 SHA256 校验文件..."
(
    cd "$OUTPUT_DIR"
    shasum -a 256 "${APP_NAME}-${TAG}.dmg" "${APP_NAME}-${TAG}.zip" > SHA256SUMS.txt
)

log "本地打包完成！产物位于 $OUTPUT_DIR:"
ls -lh "$OUTPUT_DIR"
printf "\n验证无误后，可执行以下命令发布到 GitHub Release:\n"
printf "  ./scripts/publish-release.sh --version %s\n" "$VERSION"
