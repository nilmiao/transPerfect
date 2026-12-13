#!/usr/bin/env bash
# 下载 ECDICT（开源英汉词典数据，MIT 许可）的 CSV 并导入为本地词库。
#
# 用法：
#   scripts/fetch-dict.sh              下载并导入
#   scripts/fetch-dict.sh <本地.csv>    跳过下载，直接导入已有的 CSV
#
# 前置：先跑过 scripts/build.sh。
# 结果：~/Library/Application Support/TransPerfect/ecdict.db，下载的 CSV 导入后删除。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/build/TransPerfect.app/Contents/MacOS/TransPerfect"
URL="https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv"

[[ -x "$BIN" ]] || { echo "FAIL: 还没构建，先运行 scripts/build.sh"; exit 1; }

if [[ -n "${1:-}" ]]; then
    "$BIN" --import "$1"
else
    TMP="$(mktemp -d "${TMPDIR:-/tmp}/transperfect-dict.XXXXXX")"
    trap 'rm -rf "$TMP"' EXIT
    echo "==> 下载 $URL"
    curl -fL --retry 2 -o "$TMP/ecdict.csv" "$URL"
    SIZE="$(stat -f %z "$TMP/ecdict.csv")"
    # 完整文件约 60 MB 以上，过小说明下载到的是错误页
    [[ "$SIZE" -gt 10000000 ]] || { echo "FAIL: 下载的文件只有 $SIZE 字节，不像完整词库"; exit 1; }
    "$BIN" --import "$TMP/ecdict.csv"
fi

"$BIN" --selfcheck
"$BIN" --lookup running
