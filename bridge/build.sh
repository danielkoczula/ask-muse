#!/bin/zsh
# Bundles the helper into directory $1 from our muse-client copy (MUSE_CLIENT, default ../muse-client).
# Runs on Node, not Bun: Bun's ws drops HTTP status codes, which we need to tell a sleeping VM from a rejected pairing.
set -e
here="${0:A:h}"; client="${MUSE_CLIENT:-${here:h:h}/muse-client}"
[[ -f "$client/src/index.ts" && -d "$client/node_modules/ws" ]] || { echo "brak $client (git clone + bun install)" >&2; exit 1 }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cp "$here"/{main,connect,watch}.ts "$work"; mkdir "$work/node_modules"
ln -s "$client/src" "$work/node_modules/muse-client-src"
(cd "$work" && bun build main.ts --target=node --format=esm --outfile "$work/ask-muse-net.mjs" >/dev/null)
mkdir -p "$1"; mv "$work/ask-muse-net.mjs" "$1/"; cp "$here/ask-muse-net" "$1/"; chmod +x "$1/ask-muse-net"
