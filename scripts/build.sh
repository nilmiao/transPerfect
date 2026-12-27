#!/usr/bin/env bash
# 构建 TransPerfect.app（arm64，release），可选安装到 /Applications。
#
# 用法：
#   scripts/build.sh            构建到 build/TransPerfect.app 并自检
#   scripts/build.sh --install  构建、自检后安装到 /Applications/TransPerfect.app
#   scripts/build.sh --test     只跑单元测试
#
# 自检内容：Info.plist 语法、可执行文件架构为 arm64、签名校验、词库状态。
# 签名身份：环境变量 TRANSPERFECT_SIGN_ID 指定，不指定就用 ad-hoc。
# 应用把翻译服务的密钥存在钥匙串里，钥匙串按签名认应用：ad-hoc 每次构建都算新应用，
# 重新构建后读密钥会被系统再问一次；用固定身份就不会。本机日常构建：
#   TRANSPERFECT_SIGN_ID="<本机代码签名证书名>" scripts/build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/TransPerfect.app"
DEST="/Applications/TransPerfect.app"
BUNDLE_ID="app.transperfect.TransPerfect"
SIGN_ID="${TRANSPERFECT_SIGN_ID:--}"

cd "$ROOT"

if [[ "${1:-}" == "--test" ]]; then
    swift test
    exit 0
fi

echo "==> swift build (release, arm64)"
# 先把输出存下来再判退出码，避免管道吞掉编译失败后拿旧二进制打包
if ! OUT="$(swift build -c release --arch arm64 2>&1)"; then
    echo "$OUT" | tail -40
    echo "FAIL: 编译失败，未打包未安装"
    exit 1
fi
BIN="$(swift build -c release --arch arm64 --show-bin-path)/TransPerfect"

echo "==> 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TransPerfect"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# 图标由 scripts/make-icon.swift 生成后入库；缺了不影响功能，只是显示默认图标
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"
else
    echo "提示：没有 Resources/AppIcon.icns，运行 swift scripts/make-icon.swift 生成"
fi

echo "==> 签名（身份: ${SIGN_ID}）"
codesign --force --options runtime --sign "$SIGN_ID" "$APP"

echo "==> 自检"
plutil -lint "$APP/Contents/Info.plist"
ARCH="$(lipo -archs "$APP/Contents/MacOS/TransPerfect")"
[[ "$ARCH" == "arm64" ]] || { echo "FAIL: 架构是 $ARCH，期望 arm64"; exit 1; }
echo "arch=$ARCH"
codesign --verify --strict "$APP" && echo "codesign=ok"
"$APP/Contents/MacOS/TransPerfect" --selfcheck

if [[ "${1:-}" == "--install" ]]; then
    if [[ -e "$DEST" ]]; then
        EXISTING="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)"
        if [[ "$EXISTING" != "$BUNDLE_ID" ]]; then
            echo "FAIL: $DEST 已存在但不是 TransPerfect（${EXISTING}），不覆盖"
            exit 1
        fi
        pkill -x TransPerfect 2>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x TransPerfect >/dev/null || break; sleep 0.2; done
        rm -rf "$DEST"
    fi
    ditto "$APP" "$DEST"
    xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
    echo "==> 已安装到 $DEST"
fi
