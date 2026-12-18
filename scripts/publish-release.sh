#!/usr/bin/env bash
set -euo pipefail

# IPASigner 上传本地打包产物到 GitHub Release 脚本
#
# 前置条件：先运行 ./scripts/package.sh --version <版本号> 在 build-signed/ 下生成安装包并完成自测。
#
# 用法示例：
#   ./scripts/publish-release.sh --version 1.0.0
#   ./scripts/publish-release.sh --version 1.0.0 --draft
#   ./scripts/publish-release.sh --version 1.0.0 --notes-file release-notes.md

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="IPASigner"
OUTPUT_DIR="$ROOT_DIR/build-signed"

VERSION=""
NOTES_FILE=""
DRAFT=false
PRERELEASE=false

usage() {
    cat <<EOF
用法: $0 --version <版本号> [选项]

必需参数:
  --version <x.y.z>       要发布的版本号（需与 build-signed/ 中已打包的版本一致）

可选参数:
  --notes-file <路径>     Release 更新说明文件（未提供时自动使用 GitHub --generate-notes）
  --draft                 先创建为草稿（Draft），确认后再在网页端公开
  --prerelease            标记为预发布版本（Pre-release）
  -h, --help              显示帮助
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
        --notes-file)
            NOTES_FILE="${2:-}"
            shift 2
            ;;
        --draft)
            DRAFT=true
            shift
            ;;
        --prerelease)
            PRERELEASE=true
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

command -v gh >/dev/null 2>&1 || err "未找到 gh CLI，请先安装: brew install gh"
gh auth status >/dev/null 2>&1 || err "gh 尚未登录，请先执行: gh auth login"

DMG_PATH="$OUTPUT_DIR/${APP_NAME}-${TAG}.dmg"
ZIP_PATH="$OUTPUT_DIR/${APP_NAME}-${TAG}.zip"
SUMS_PATH="$OUTPUT_DIR/SHA256SUMS.txt"

[[ -f "$DMG_PATH" ]] || err "未找到 DMG 安装包: $DMG_PATH（请先运行 ./scripts/package.sh --version $VERSION）"
[[ -f "$ZIP_PATH" ]] || err "未找到 ZIP 归档: $ZIP_PATH（请先运行 ./scripts/package.sh --version $VERSION）"

cd "$ROOT_DIR"

if gh release view "$TAG" >/dev/null 2>&1; then
    err "GitHub Release $TAG 已存在，为避免覆盖已发布版本，请先递增版本号或手动处理旧 Release。"
fi

log "准备上传以下本地产物到 GitHub Release ($TAG):"
ASSETS=("$DMG_PATH" "$ZIP_PATH")
if [[ -f "$SUMS_PATH" ]]; then
    ASSETS+=("$SUMS_PATH")
fi
ls -lh "${ASSETS[@]}"

if ! git rev-parse "$TAG" >/dev/null 2>&1; then
    log "创建并推送 Git tag: $TAG"
    git tag -a "$TAG" -m "Release ${TAG}"
fi
git push origin "$TAG"

GH_ARGS=(
    release create "$TAG"
    "${ASSETS[@]}"
    --title "${APP_NAME} ${TAG}"
)

if [[ -n "$NOTES_FILE" ]]; then
    [[ -f "$NOTES_FILE" ]] || err "未找到说明文件: $NOTES_FILE"
    GH_ARGS+=(--notes-file "$NOTES_FILE")
else
    GH_ARGS+=(--generate-notes)
fi

if [[ "$DRAFT" == true ]]; then
    GH_ARGS+=(--draft)
fi
if [[ "$PRERELEASE" == true ]]; then
    GH_ARGS+=(--prerelease)
fi

log "创建 GitHub Release 并上传安装包..."
gh "${GH_ARGS[@]}"

log "发布完成！Release 页面:"
gh release view "$TAG" --json url --jq .url
