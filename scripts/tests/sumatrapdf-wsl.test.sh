#!/usr/bin/env bash
set -euo pipefail

script_dir=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH='' cd "${script_dir}/../.." && pwd)
# shellcheck source=../install/wsl-extras.sh
# shellcheck disable=SC1091
source "${repo_root}/scripts/install/wsl-extras.sh"
viewer_wrapper="${repo_root}/stow/base/.local/bin/sumatrapdf-wsl"
test_root=$(mktemp -d)
trap 'rm -rf "${test_root}"' EXIT
test_home="${test_root}/home"

mkdir -p "${test_home}" "${test_root}/local/SumatraPDF" "${test_root}/bin"
cat > "${test_root}/bin/pwsh" <<'MOCK'
#!/usr/bin/env bash
if [[ "$*" == *'Write-Output $Env:LOCALAPPDATA'* ]]; then
    printf '%s\n' "$MOCK_LOCALAPPDATA"
fi
MOCK
cat > "${test_root}/bin/wslpath" <<'MOCK'
#!/usr/bin/env bash
if [ "$1" = -w ]; then
    printf 'WIN:%s\n' "$2"
else
    printf '%s\n' "$1"
fi
MOCK
chmod +x "${test_root}/bin/pwsh" "${test_root}/bin/wslpath"
touch "${test_root}/local/SumatraPDF/SumatraPDF.exe"

PATH=/usr/bin:/bin MOCK_LOCALAPPDATA="${test_root}/local" \
    install_sumatra_pdf "${test_home}" "${test_root}/bin/pwsh" \
    "${test_root}/bin/wslpath" >/dev/null
[ "$(readlink "${test_home}/bin/SumatraPDF.exe")" = \
    "${test_root}/local/SumatraPDF/SumatraPDF.exe" ]

rm "${test_home}/bin/SumatraPDF.exe" \
    "${test_root}/local/SumatraPDF/SumatraPDF.exe"
mkdir -p "${test_root}/local/Programs/SumatraPDF"
touch "${test_root}/local/Programs/SumatraPDF/SumatraPDF.exe"
PATH=/usr/bin:/bin MOCK_LOCALAPPDATA="${test_root}/local" \
    install_sumatra_pdf "${test_home}" "${test_root}/bin/pwsh" \
    "${test_root}/bin/wslpath" >/dev/null
[ "$(readlink "${test_home}/bin/SumatraPDF.exe")" = \
    "${test_root}/local/Programs/SumatraPDF/SumatraPDF.exe" ]

rm "${test_home}/bin/SumatraPDF.exe" \
    "${test_root}/local/Programs/SumatraPDF/SumatraPDF.exe"
if PATH=/usr/bin:/bin MOCK_LOCALAPPDATA="${test_root}/local" \
    install_sumatra_pdf "${test_home}" "${test_root}/bin/pwsh" \
    "${test_root}/bin/wslpath" >/dev/null 2>"${test_root}/error"; then
    echo 'Missing SumatraPDF executable was accepted.' >&2
    exit 1
fi

cat > "${test_root}/bin/SumatraPDF.exe" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
cat > "${test_root}/bin/pwsh.exe" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
cat > "${test_root}/bin/init" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
    */SumatraPDF.exe) printf '%s\n' "$@" > "$SUMATRA_ARG_LOG" ;;
    */pwsh.exe) printf '%s\n' "$@" > "$SUMATRA_FOCUS_LOG" ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "${test_root}/bin/SumatraPDF.exe" \
    "${test_root}/bin/pwsh.exe" "${test_root}/bin/init"
touch "${test_root}/source file.tex" "${test_root}/output file.pdf"
PATH="${test_root}/bin:${PATH}" \
    SUMATRA_WSL_INIT_BIN="${test_root}/bin/init" \
    SUMATRA_ARG_LOG="${test_root}/args" \
    SUMATRA_FOCUS_LOG="${test_root}/focus-args" \
    "${viewer_wrapper}" -reuse-instance -forward-search \
    "${test_root}/source file.tex" 12 "${test_root}/output file.pdf"
mapfile -t args < "${test_root}/args"
[ "${args[0]}" = "${test_root}/bin/SumatraPDF.exe" ]
[ "${args[1]}" = -reuse-instance ]
[ "${args[2]}" = -forward-search ]
[ "${args[3]}" = "WIN:${test_root}/source file.tex" ]
[ "${args[4]}" = 12 ]
[ "${args[5]}" = "WIN:${test_root}/output file.pdf" ]
mapfile -t focus_args < "${test_root}/focus-args"
[ "${focus_args[0]}" = "${test_root}/bin/pwsh.exe" ]
[ "${focus_args[1]}" = -NoProfile ]
[ "${focus_args[4]}" = -File ]
[ "${focus_args[6]}" = "WIN:${test_root}/output file.pdf" ]

cat > "${test_root}/bin/wslpath" <<'MOCK'
#!/usr/bin/env bash
[ "$1" = -w ]
path=${2//\//\\}
printf '%s%s\n' '\\wsl.localhost\archlinux' "$path"
MOCK
chmod +x "${test_root}/bin/wslpath"
PATH="${test_root}/bin:${PATH}" \
    SUMATRA_WSL_INIT_BIN="${test_root}/bin/init" \
    SUMATRA_ARG_LOG="${test_root}/args" \
    SUMATRA_FOCUS_LOG="${test_root}/focus-args" \
    "${viewer_wrapper}" -reuse-instance -forward-search \
    "${test_root}/source file.tex" 12 "${test_root}/output file.pdf"
mapfile -t args < "${test_root}/args"
expected_tex='\\wsl$\archlinux'"${test_root//\//\\}"'\source file.tex'
expected_pdf='\\wsl$\archlinux'"${test_root//\//\\}"'\output file.pdf'
[ "${args[3]}" = "${expected_tex}" ]
[ "${args[5]}" = "${expected_pdf}" ]

echo 'SumatraPDF WSL tests passed'
