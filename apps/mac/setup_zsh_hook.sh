#!/bin/bash
ZSHRC="$HOME/.zshrc"

HOOK_CODE="
# Nook CLI Hook
nb_preexec() {
    local cmd="\$1"
    if [[ "\$cmd" == ssh* ]] || [[ "\$cmd" == git*push* ]] || [[ "\$cmd" == stripe* ]] || [[ "\$cmd" == vercel* ]]; then
        local payload="{\"type\": \"cli_event\", \"command\": \"\$cmd\"}"
        echo "\$payload" | nc -G 1 -U "\$HOME/Library/Application Support/Nook/nb.sock" &>/dev/null &
    fi
}
autoload -Uz add-zsh-hook
add-zsh-hook preexec nb_preexec
"

if ! grep -q "nb_preexec" "$ZSHRC"; then
    echo "$HOOK_CODE" >> "$ZSHRC"
    echo "Hook added to .zshrc"
else
    echo "Hook already in .zshrc"
fi
