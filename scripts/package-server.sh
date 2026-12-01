#!/bin/bash
# Packages a Spar server for deployment: a folder holding the server's executable, SparNative's
# resource bundle (the page and renderer) beside it, and the app's `Assets` folder, copied from
# the app's source with links followed. Copy the folder to the machine that runs it.
#
#   scripts/package-server.sh <Server> [<folder>] [-- <swift build options>]
#
#   <folder>   Where to put it (default: .build/server/<Server>); replaced if it exists.
#
# On Linux the build links Swift's runtime in (`--static-swift-stdlib`), so the folder runs on a
# machine without Swift. For example: scripts/package-server.sh WorkspaceServer

set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
    echo "package-server: $*" >&2
    exit 1
}

server=""
folder=""
build=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --) shift; build=("$@"); break ;;
        -*) fail "unknown option $1" ;;
        *)
            if [[ -z $server ]]; then
                server=$1
            elif [[ -z $folder ]]; then
                folder=$1
            else
                fail "unexpected argument $1"
            fi
            shift
            ;;
    esac
done
[[ -n $server ]] || fail "usage: scripts/package-server.sh <Server> [<folder>] [-- <swift build options>]"
folder=${folder:-.build/server/$server}

options=(-c release)
[[ $(uname) == Linux ]] && options+=(--static-swift-stdlib)
options+=(${build[@]+"${build[@]}"})

echo "package-server: building $server in release"
swift build "${options[@]}" --product "$server" >/dev/null || fail "$server didn't build"
bin=$(swift build "${options[@]}" --show-bin-path)

rm -rf "$folder"
mkdir -p "$folder"
cp "$bin/$server" "$folder/$server"

# Resource bundles: the page and renderer, and any other module's the server uses. The build
# folder is shared and keeps bundles of modules since renamed, so only those whose names the
# executable holds. The graph inspector's renderer is only for debug builds.
for resources in "$bin"/*.resources "$bin"/*.bundle; do
    [[ -d $resources ]] || continue
    module=$(basename "${resources%.*}")
    # The server's own bundle, if it still has one, holds its Assets folder, which nothing in the
    # executable names.
    if [[ $module == *"_$server" ]] ||
        grep -qaE "(^|[^A-Za-z0-9_])$module([^A-Za-z0-9_]|$)" "$bin/$server"; then
        cp -R "$resources" "$folder/"
    fi
done
compgen -G "$folder/Spar_SparNative.*" >/dev/null || fail "Spar's page and renderer weren't found in $bin"
find "$folder" -path '*/plugins/devtools.js' -delete

# The app's images are in the server's target's source folder; links in it are followed, so the
# folder holds no link to this machine.
assets_source=$(scripts/assets-source.sh "$server")
if [[ -n $assets_source ]]; then
    cp -RL "$assets_source" "$folder/Assets"
    echo "package-server: assets: $(find "$folder/Assets" -type f | wc -l | tr -d ' ') file(s) from $assets_source"
fi
echo "package-server: $folder"
