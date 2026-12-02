#!/bin/bash
# Builds extensions for a Spar server: each a flat bundle, `<id>.sparextension`, of its manifest
# and helper, sealed with the publisher's key, in a folder a server's `ServerExtensions` names
# (docs/server.md). The public key goes beside them as `extensions.pub`.
#
#   scripts/server-extensions.sh <folder> <Product>=<id>:<element>[,<element>...] ...
#       [--keys <folder>] [-- <swift build options>]
#
#   --keys <folder>   Where the publisher's key pair is, made there if there's none (default:
#                     .build/extension-keys).
#
# For example: scripts/server-extensions.sh .build/server-extensions Stamps=stamps:card

set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
    echo "server-extensions: $*" >&2
    exit 1
}

folder=""
keys=.build/extension-keys
extensions=()
build=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --keys) keys=${2:?}; shift 2 ;;
        --) shift; build=("$@"); break ;;
        -*) fail "unknown option $1" ;;
        *)
            if [[ -z $folder ]]; then
                folder=$1
            else
                [[ $1 =~ ^[^=]+=[a-z][a-z0-9-]*:.+$ ]] || fail "$1 isn't <Product>=<id>:<element>,..."
                extensions+=("$1")
            fi
            shift
            ;;
    esac
done
[[ -n $folder && ${#extensions[@]} -gt 0 ]] ||
    fail "usage: scripts/server-extensions.sh <folder> <Product>=<id>:<element>,... [--keys <folder>]"

swift build ${build[@]+"${build[@]}"} --product spar-sign >/dev/null || fail "spar-sign didn't build"
for spec in "${extensions[@]}"; do
    swift build ${build[@]+"${build[@]}"} --product "${spec%%=*}" >/dev/null || fail "${spec%%=*} didn't build"
done
bin=$(swift build ${build[@]+"${build[@]}"} --show-bin-path)

mkdir -p "$folder" "$keys"
public_key=$("$bin/spar-sign" keys "$keys" | tail -1) || fail "spar-sign couldn't make or read the keys in $keys"
printf '%s' "$public_key" >"$folder/extensions.pub"
for spec in "${extensions[@]}"; do
    helper=${spec%%=*}
    rest=${spec#*=}
    id=${rest%%:*}
    elements=${rest#*:}
    bundle="$folder/$id.sparextension"
    rm -rf "$bundle"
    mkdir -p "$bundle"
    cp "$bin/$helper" "$bundle/$helper"
    printf '{"id":"%s","protocol":[5,5],"elements":["%s"],"executable":"%s"}' \
        "$id" "${elements//,/\",\"}" "$helper" >"$bundle/manifest.json"
    "$bin/spar-sign" sign "$bundle" "$keys/ed25519-private.key" || fail "spar-sign couldn't sign $bundle"
    "$bin/spar-sign" verify "$bundle" "$public_key" >/dev/null || fail "$bundle doesn't verify"
    echo "server-extensions: $bundle"
done
