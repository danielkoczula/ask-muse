#!/bin/zsh
# Builds ask-muse and installs it, plus the Claude Code skill. Never overwrites someone else's file.
set -e
cd "${0:A:h}"
bin="$HOME/.local/bin/ask-muse"; link="$HOME/.claude/skills/delegate-to-muse"
client="${MUSE_CLIENT:-${PWD:h}/muse-client}"
missing=()
(( $+commands[swift] )) || missing+=("Swift 6: xcode-select --install")
(( $+commands[bun] )) || missing+=("Bun: https://bun.sh")
{ (( $+commands[node] )) && node -e 'process.exit(+process.versions.node.split(".")[0] >= 22 ? 0 : 1)' } || missing+=("Node.js 22 lub nowszy: https://nodejs.org")
[[ -f "$client/src/index.ts" ]] || missing+=("$client: git clone -b ask-muse https://github.com/danielkoczula/muse-client ${(q)client}")
[[ ! -f "$client/src/index.ts" || -d "$client/node_modules/ws" ]] || missing+=("zależności muse-client: (cd ${(q)client} && bun install --frozen-lockfile --ignore-scripts)")
if (( $#missing )); then
  echo "Przed instalacją brakuje:" >&2; print -rl -- "  - "$^missing >&2; exit 1
fi
if [[ -e "$bin" ]] && ! "$bin" --version 2>/dev/null </dev/null | grep -q '^ask-muse '; then
  echo "$bin istnieje i nie jest to ask-muse, przerywam" >&2; exit 1
fi
swift build -c release
bridge/build.sh "$HOME/.local/libexec/ask-muse"
mkdir -p "${bin:h}"
cp "$(swift build -c release --show-bin-path)/ask-muse" "$bin.new" && mv "$bin.new" "$bin"
if [[ ! -d "$HOME/.claude" ]]; then echo "Nie widzę Claude Code (~/.claude), skilla nie podłączam"
elif [[ -L "$link" || ! -e "$link" ]]; then mkdir -p "${link:h}"; ln -sfn "$PWD/skill/delegate-to-muse" "$link"
else echo "$link istnieje, skilla nie podłączam" >&2; fi
"$bin" --version
(( ${path[(Ie)${bin:h}]} )) || echo "Dodaj do ~/.zshrc: export PATH=\"\$HOME/.local/bin:\$PATH\""
