#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
lua - "$repo_root/stow/base/.config/wezterm/wezterm.lua" <<'LUA'
local config_path = arg[1]
local function check(target, domains, expected)
    package.loaded.wezterm = {
        target_triple = target,
        config_builder = function() return {} end,
        default_wsl_domains = function()
            assert(target:find("windows"), "WSL discovery must only run on Windows")
            return domains
        end,
        font_with_fallback = function(fonts) return fonts end,
        action = { SendKey = function(key) return key end },
    }
    local config = dofile(config_path)
    assert(config.default_domain == expected,
        string.format("Expected %s, got %s", tostring(expected), tostring(config.default_domain)))
end

check("x86_64-pc-windows-msvc", {
    { name = "WSL:alarm", distribution = "alarm" },
}, "WSL:alarm")
check("aarch64-pc-windows-msvc", {
    { name = "WSL:docker-desktop", distribution = "docker-desktop" },
    { name = "WSL:docker-desktop-data", distribution = "docker-desktop-data" },
    { name = "WSL:Ubuntu", distribution = "Ubuntu" },
}, "WSL:Ubuntu")
check("x86_64-pc-windows-msvc", {}, nil)
check("x86_64-pc-windows-msvc", {
    { name = "WSL:docker-desktop", distribution = "docker-desktop" },
}, nil)
check("x86_64-unknown-linux-gnu", {}, nil)
check("aarch64-apple-darwin", {}, nil)
print("WezTerm domain selection tests passed")
LUA

rg -Fq 'shell-exec --hide-window zebar.exe start-widget-preset --pack zetshell --widget-name surface-bar --preset internal-monitor' \
    "$repo_root/windows/glazewm/config.surface.yaml"
