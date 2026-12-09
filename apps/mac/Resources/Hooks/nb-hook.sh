#!/bin/sh
# Nook hook relay — always exits 0, never blocks Claude Code
HOOK_DIR="$(dirname "$0")"
PY=""
if [ "$(uname -s)" = "Darwin" ]; then
    xcode-select -p >/dev/null 2>&1 && PY=/usr/bin/python3
else
    PY=$(command -v python3 2>/dev/null)
fi
out=""
if [ -n "$PY" ]; then
    out=$("$PY" "$HOOK_DIR/nb-hook.py" "$@" 2>/dev/null)
    rc=$?
    if [ "$rc" -ne 0 ] || [ -z "$out" ]; then
        out=""
    fi
fi
if [ -n "$out" ]; then
    printf '%s\n' "$out"
else
    # Copilot is fail-closed — must always output valid JSON even when python3 is absent or crashes.
    # Antigravity needs a decision on PreToolUse: "ask" leaves it to its own rules and prompt.
    _cop=0; _perm=0; _agy=0; _pre=0
    for _a in "$@"; do
        case "$_a" in
            copilot) _cop=1 ;;
            antigravity) _agy=1 ;;
            permissionRequest|PermissionRequest) _perm=1 ;;
            PreToolUse) _pre=1 ;;
        esac
    done
    if [ "$_cop" -eq 1 ]; then
        if [ "$_perm" -eq 1 ]; then
            printf '{"permissionDecision":"ask"}\n'
        else
            printf '{}\n'
        fi
    elif [ "$_agy" -eq 1 ] && [ "$_pre" -eq 1 ]; then
        printf '{"decision":"ask"}\n'
    fi
fi
exit 0
