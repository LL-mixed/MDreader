#!/usr/bin/env bash
# Read only the expected entries, without extracting the rest of the package.
set -euo pipefail

if [[ $# -lt 2 ]]; then
    echo "用法：bash tools/check-release-notices.sh android|macos|windows|linux|tui 包路径..." >&2
    exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "$1" in
    android) prefix="assets/" ;;
    macos) prefix="MDreader.app/Contents/Resources/" ;;
    windows|linux|tui) prefix="" ;;
    *) echo "未知平台：$1" >&2; exit 2 ;;
esac
platform="$1"
shift

for package in "$@"; do
    case "$platform" in
        linux|tui) read_entry=(tar -xOzf "$package") ;;
        *) read_entry=(unzip -p "$package") ;;
    esac
    for name in LICENSE THIRD_PARTY_NOTICES.md; do
        if ! "${read_entry[@]}" "$prefix$name" | cmp - "$root/$name"; then
            echo "$package 中的 $prefix$name 缺失或与仓库不一致，请重新打包。" >&2
            exit 1
        fi
    done
    echo "许可证校验通过：$package"
done
