#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
INIT_SCRIPT="${SCRIPT_DIR}/../init-local-config.sh"
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "${TEST_ROOT}"' EXIT

test_home="${TEST_ROOT}/home"
mkdir -p "${test_home}/.codex"

HOME="${test_home}" "${INIT_SCRIPT}" --dry-run
if find "${test_home}" -type f | grep -q .; then
    echo "FAIL: dry-run must not create local configuration" >&2
    exit 1
fi

wsl_home="${TEST_ROOT}/wsl-home"
mkdir -p "${wsl_home}"
HOME="${wsl_home}" "${INIT_SCRIPT}" --profile=wsl
for expected in \
    .codex/config.toml \
    .codex-work/config.toml \
    .claude/settings.json \
    .claude-work/settings.json \
    .gitconfig.local \
    .config/atcoder-cli-nodejs/config.json; do
    if [ ! -f "${wsl_home}/${expected}" ]; then
        echo "FAIL: WSL profile should initialize ${expected}" >&2
        exit 1
    fi
done
for desktop_only in \
    .config/hypr/settings.local.lua \
    .config/switch-audio/config.env \
    .config/zetshell/dashboard.json; do
    if [ -e "${wsl_home}/${desktop_only}" ]; then
        echo "FAIL: WSL profile must not initialize ${desktop_only}" >&2
        exit 1
    fi
done

symlink_home="${TEST_ROOT}/symlink-home"
external_config="${TEST_ROOT}/external-config"
mkdir -p "${symlink_home}" "${external_config}"
ln -s "${external_config}" "${symlink_home}/.config"
if HOME="${symlink_home}" "${INIT_SCRIPT}" --profile=desktop \
    >"${TEST_ROOT}/symlink-stdout" 2>"${TEST_ROOT}/symlink-stderr"; then
    echo "FAIL: local config should reject symlinked target parents" >&2
    exit 1
fi
if find "${external_config}" -mindepth 1 -print -quit | grep -q . \
    || find "${symlink_home}" -type f -print -quit | grep -q .; then
    echo "FAIL: local config preflight should fail before creating any file" >&2
    exit 1
fi

HOME="${test_home}" "${INIT_SCRIPT}"
for expected in \
    .codex/config.toml \
    .codex-work/config.toml \
    .claude/settings.json \
    .claude-work/settings.json \
    .gitconfig.local \
    .config/hypr/settings.local.lua \
    .config/atcoder-cli-nodejs/config.json \
    .config/switch-audio/config.env \
    .config/zetshell/dashboard.json \
    .config/zetshell/file_search.json \
    .config/zetshell/launcher.json \
    .config/zetshell/quicklinks.json \
    .config/zetshell/settings.env; do
    if [ ! -f "${test_home}/${expected}" ]; then
        echo "FAIL: missing initialized local file: ${expected}" >&2
        exit 1
    fi
done

for hook in PreToolUse PostToolUse Stop; do
    if ! jq -e --arg hook "${hook}" '.hooks[$hook] | length > 0' \
        "${test_home}/.claude/settings.json" >/dev/null; then
        echo "FAIL: initialized Claude settings should register ${hook}" >&2
        exit 1
    fi
done
if jq -e '.hooks.PostCompact' "${test_home}/.claude/settings.json" >/dev/null; then
    echo "FAIL: PostCompact must not return unsupported context output" >&2
    exit 1
fi
if jq -e '
    [.hooks[][]?.hooks[]?.command]
    | any(test("session-summary|auto-save-session|load-session-summary|compact-session-anchor|pre-compact-gate"))
' "${test_home}/.claude/settings.json" >/dev/null; then
    echo "FAIL: initialized Claude settings must not register session-summary hooks" >&2
    exit 1
fi
if ! jq -e '
    [.hooks[][]?.hooks[]?.command]
    | length > 0 and all(startswith("bash ~/.claude-work/scripts/"))
' "${test_home}/.claude-work/settings.json" >/dev/null; then
    echo "FAIL: initialized work Claude hooks should use work-profile scripts" >&2
    exit 1
fi

git_config="${test_home}/.gitconfig.local"
if [ "$(git config --file "${git_config}" user.name)" != "zetlov" ]; then
    echo "FAIL: initialized Git name should be zetlov" >&2
    exit 1
fi
if [ "$(git config --file "${git_config}" user.email)" != "90176249+zetlov@users.noreply.github.com" ]; then
    echo "FAIL: initialized Git email should use the GitHub noreply address" >&2
    exit 1
fi
if grep -Eqi '@(gmail|outlook|hotmail|icloud|yahoo)\.' "${git_config}"; then
    echo "FAIL: initialized Git config must not contain a personal email domain" >&2
    exit 1
fi

printf 'keep me\n' > "${test_home}/.codex/config.toml"
printf 'keep work config\n' > "${test_home}/.codex-work/config.toml"
printf 'keep work settings\n' > "${test_home}/.claude-work/settings.json"
cat > "${test_home}/.gitconfig.local" <<'EOF'
[user]
	name = Local Override
	email = local@example.invalid
EOF
HOME="${test_home}" "${INIT_SCRIPT}"
if [ "$(cat "${test_home}/.codex/config.toml")" != "keep me" ]; then
    echo "FAIL: existing local configuration must not be overwritten" >&2
    exit 1
fi
if [ "$(cat "${test_home}/.codex-work/config.toml")" != "keep work config" ] || \
    [ "$(cat "${test_home}/.claude-work/settings.json")" != "keep work settings" ]; then
    echo "FAIL: existing work-profile configuration must not be overwritten" >&2
    exit 1
fi
if [ "$(git config --file "${git_config}" user.name)" != "Local Override" ] || \
    [ "$(git config --file "${git_config}" user.email)" != "local@example.invalid" ]; then
    echo "FAIL: existing local Git identity must not be overwritten" >&2
    exit 1
fi

echo "local config tests passed"
