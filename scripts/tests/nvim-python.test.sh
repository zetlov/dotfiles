#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)

if ! command -v lua >/dev/null 2>&1; then
    printf 'FAIL: Lua is required for Neovim Python configuration checks\n' >&2
    exit 1
fi

lua "${ROOT_DIR}/scripts/tests/nvim-python.test.lua" "${ROOT_DIR}/stow/base/.config/nvim/lua/plugins"

printf 'Neovim Python configuration checks passed.\n'
