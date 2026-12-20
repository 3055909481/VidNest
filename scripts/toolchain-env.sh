#!/usr/bin/env bash
# 在工作区本地启用便携工具链（Rust/GNU + MinGW + Flutter）。
# 用法（Git Bash）：source scripts/toolchain-env.sh
# 不会修改系统 PATH / 注册表。
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$ROOT/.toolchain"

if [ ! -d "$TC" ]; then
  echo "toolchain not installed at $TC" >&2
  return 1 2>/dev/null || exit 1
fi

export RUSTUP_HOME="$TC/rust/rustup"
export CARGO_HOME="$TC/rust/cargo"
export PUB_CACHE="$TC/flutter-pub-cache"
export PATH="$TC/rust/cargo/bin:$TC/mingw/w64devkit/bin:$TC/flutter/bin:$PATH"

echo "portable toolchain enabled:"
echo "  rustc:   $(rustc --version 2>/dev/null || echo missing)"
echo "  flutter: $(flutter --version 2>/dev/null | head -1 || echo missing)"
