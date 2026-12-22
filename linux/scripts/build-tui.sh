#!/usr/bin/env bash
#
# build-tui.sh — 构建 MDreader TUI（纯 Rust，无 GTK 依赖）并打包为版本化 tarball。
#
# TUI 是独立 crate（tui/，包名 mdreader-tui），不依赖 GTK4/WebKitGTK6，因此可以在
# 任意能跑 cargo 的平台本地构建。注意：本地构建产物是宿主机原生格式（如 macOS 上为
# Mach-O），不能直接拷给 Linux 用——分发到 Linux 请在目标 Linux 机器上构建或交叉编译。
#
# 流程：
#   1. cd ../tui && cargo build --release（出 mdreader-tui）
#   2. strip（若可用）缩小体积
#   3. 归拢到 linux/outputs/，打 gzip tarball：mdreader-tui-{version}-{arch}.tar.gz
#
# 产物：
#   linux/outputs/mdreader-tui               # 可直接运行的二进制
#   linux/outputs/mdreader-tui-{ver}-{arch}.tar.gz
#
# 用法：
#   ./scripts/build-tui.sh            # 构建 + 打包
#   ./scripts/build-tui.sh --no-tar   # 只构建，不打 tarball
#   ./scripts/build-tui.sh --debug    # Debug 构建（默认 Release）
#   ./scripts/build-tui.sh --clean    # 构建前 clean
#
set -euo pipefail

# linux/scripts/ -> linux/；构建在 ../tui 下进行，但产物归拢回 linux/outputs/
LINUX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUI_DIR="$(cd "$LINUX_DIR/../tui" && pwd)"
OUTPUTS_DIR="$LINUX_DIR/outputs"
BIN_NAME="mdreader-tui"

PROFILE="release"
MAKE_TAR=1
DO_CLEAN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-tar) MAKE_TAR=0; shift ;;
        --debug)  PROFILE="dev"; shift ;;
        --clean)  DO_CLEAN=1; shift ;;
        -h|--help)
            sed -n '2,/^$/p' "$0" | sed 's/^# \?//'
            exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

CARGO_ARGS=()
if [[ "$PROFILE" == "release" ]]; then
    CARGO_ARGS+=(--release)
fi

echo "▶ 配置: $PROFILE  打包: $([ $MAKE_TAR = 1 ] && echo yes || echo no)"

# --- 1. 校验 cargo -----------------------------------------------------------
if ! command -v cargo >/dev/null 2>&1; then
    echo "✗ 未找到 cargo。请先安装 Rust 工具链（https://rustup.rs）" >&2
    exit 1
fi

# --- 2. clean（可选）--------------------------------------------------------
cd "$TUI_DIR"
if [[ $DO_CLEAN = 1 ]]; then
    echo "▶ cargo clean"
    cargo clean
fi

# --- 3. 构建 -----------------------------------------------------------------
echo "▶ (in tui/) cargo build ${CARGO_ARGS[*]}"
BUILD_LOG="$OUTPUTS_DIR.build.log"
mkdir -p "$(dirname "$BUILD_LOG")"
if ! cargo build "${CARGO_ARGS[@]}" > "$BUILD_LOG" 2>&1; then
    echo "✗ 构建失败，完整日志见 $BUILD_LOG" >&2
    tail -30 "$BUILD_LOG" >&2
    exit 1
fi

# --- 4. 定位产物 -------------------------------------------------------------
if [[ "$PROFILE" == "release" ]]; then
    BUILT="$TUI_DIR/target/release/$BIN_NAME"
else
    BUILT="$TUI_DIR/target/debug/$BIN_NAME"
fi
if [[ ! -x "$BUILT" ]]; then
    echo "✗ 构建产物未找到: $BUILT" >&2
    exit 1
fi

# strip 缩小体积（Cargo release 默认 strip="none"；这里显式剥符号）。失败不致命。
if [[ "$PROFILE" == "release" ]] && command -v strip >/dev/null 2>&1; then
    strip "$BUILT" 2>/dev/null || true
fi

# 版本号读 tui/Cargo.toml（最权威，与 build_info::VERSION 一致）
VERSION="$(grep -m1 '^version' "$TUI_DIR/Cargo.toml" | sed -E 's/^version *= *"([^"]+)".*/\1/')"
ARCH="$(uname -m)"
BIN_SIZE="$(du -h "$BUILT" | cut -f1)"
echo "▶ 产物: $BUILT  (v$VERSION, $ARCH, $BIN_SIZE)"

# --- 5. 归拢到 outputs/ ------------------------------------------------------
echo "▶ 归拢到 $OUTPUTS_DIR/"
rm -rf "$OUTPUTS_DIR"
mkdir -p "$OUTPUTS_DIR"
cp "$BUILT" "$OUTPUTS_DIR/$BIN_NAME"
cp "$LINUX_DIR/../LICENSE" "$LINUX_DIR/../THIRD_PARTY_NOTICES.md" "$OUTPUTS_DIR/"
chmod +x "$OUTPUTS_DIR/$BIN_NAME"
mv "$BUILD_LOG" "$OUTPUTS_DIR/build.log"

# --- 6. 打 tarball -----------------------------------------------------------
if [[ $MAKE_TAR = 1 ]]; then
    TAR_NAME="$BIN_NAME-$VERSION-$ARCH.tar.gz"
    TAR_PATH="$OUTPUTS_DIR/$TAR_NAME"
    echo "▶ 打 tarball: $TAR_NAME"
    tar -C "$OUTPUTS_DIR" -czf "$TAR_PATH" "$BIN_NAME" LICENSE THIRD_PARTY_NOTICES.md
    bash "$LINUX_DIR/../tools/check-release-notices.sh" tui "$TAR_PATH"
    TAR_SIZE="$(du -h "$TAR_PATH" | cut -f1)"
    echo "  → $TAR_PATH ($TAR_SIZE)"
fi

# --- 汇总 --------------------------------------------------------------------
echo
echo "✔ 完成。outputs/ 内容："
( cd "$OUTPUTS_DIR" && ls -lh )

echo
if [[ $MAKE_TAR = 1 ]]; then
    echo "分发：拷贝 $TAR_NAME 到目标机器，解压后把 mdreader-tui 放到 \$PATH 即可。"
    echo "      或在 Linux 桌面用：./scripts/install.sh --tui （装进 \$XDG_BIN_HOME）"
fi
echo "运行：mdreader-tui [file.md]   （不带参数则打开上次会话/文档库）"
