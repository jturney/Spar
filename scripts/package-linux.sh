#!/bin/bash
# Packages a Spar example as a Flatpak on the GNOME runtime: `.build/apps/<Product>.flatpak`, a
# single-file bundle, from the repository `.build/flatpak/repo`, which can be hosted for updates.
#
#   scripts/package-linux.sh <Product> [options]
#
#   --name <display name>      The app's name in the desktop's launcher (default: the product).
#   --app-id <id>              The Flatpak's identifier (default: dev.spar.examples.<Product>).
#   --summary <text>           The one-line description software centers show.
#   --description <text>       The paragraph software centers show under it.
#   --homepage <url>           The app's web page (default: Spar's repository).
#   --version <x.y.z>          The version (default: 1.0.0).
#   --publisher <name>         The developer software centers show (default: Spar).
#   --license <SPDX>           The app's license (default: Apache-2.0).
#   --glyph <icon name>        The icon's Adwaita symbolic icon (default:
#                              application-x-executable-symbolic).
#   --extension <Product>=<id>:<element>[,<element>...]
#                              Builds an extension's helper and ships it in
#                              /app/lib/<Product>/extensions/, signed with the publisher's key;
#                              repeat it for each extension.
#   --extension-keys <folder>  Where the publisher's key pair is, made there if there's none
#                              (default: .build/extension-keys).
#   --network                  Lets the app use the network; it has no network otherwise.
#
# The build runs in the GNOME SDK with Flathub's Swift extension, so it needs only flatpak, with
# Flathub as a remote, and Flathub's flatpak-builder (org.flatpak.Builder). Swift's runtime and Foundation are
# linked into the executables. See docs/packaging.md.

set -euo pipefail
cd "$(dirname "$0")/.."
repository=$PWD

# The GNOME runtime and the Freedesktop SDK branch its Swift extension follows.
gnome=51
# shellcheck disable=SC2034 # CI reads it for its cache key.
freedesktop=26.08

fail() {
    echo "package: $*" >&2
    exit 1
}

product=""
name=""
app_id=""
summary=""
description=""
homepage=https://github.com/jturney/Spar
version=1.0.0
publisher=Spar
license=Apache-2.0
glyph=application-x-executable-symbolic
extensions=()
keys=""
network=false
stage=false
arguments=("$@")
while [[ $# -gt 0 ]]; do
    case $1 in
        --name) name=${2:?}; shift 2 ;;
        --app-id) app_id=${2:?}; shift 2 ;;
        --summary) summary=${2:?}; shift 2 ;;
        --description) description=${2:?}; shift 2 ;;
        --homepage) homepage=${2:?}; shift 2 ;;
        --version) version=${2:?}; shift 2 ;;
        --publisher) publisher=${2:?}; shift 2 ;;
        --license) license=${2:?}; shift 2 ;;
        --glyph) glyph=${2:?}; shift 2 ;;
        --extension) extensions+=("${2:?}"); shift 2 ;;
        --extension-keys) keys=${2:?}; shift 2 ;;
        --network) network=true; shift ;;
        # Inside the build: builds the app and lays it out in /app.
        --stage) stage=true; shift ;;
        -*) fail "unknown option $1" ;;
        *) [[ -z $product ]] || fail "one product at a time"; product=$1; shift ;;
    esac
done
[[ -n $product ]] || fail "usage: scripts/package-linux.sh <Product> [options]"
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "--version $version isn't x.y.z"
name=${name:-$product}
app_id=${app_id:-dev.spar.examples.$product}
summary=${summary:-An example app made with Spar}
description=${description:-$name is one of the example apps of Spar, a declarative UI framework for Swift that draws its views in a web view.}
keys=${keys:-$repository/.build/extension-keys}
for spec in "${extensions[@]}"; do
    [[ $spec =~ ^[^=]+=[^:]+:.+$ ]] || fail "--extension $spec isn't <Product>=<id>:<element>,..."
done

# The extension tool, kept in /app only until the extensions are signed.
signer=/app/spar-sign

if $stage; then
    # Flathub's extension follows its Freedesktop SDK branch's latest Swift patch release, so the
    # build matches .swift-version's major and minor version and reports the patch it built with.
    wanted=$(cat .swift-version)
    swift=$(swift --version 2>&1 | sed -n 's/.*Swift version \([0-9][0-9.]*\).*/\1/p' | head -1)
    [[ ${swift%.*} == "${wanted%.*}" ]] ||
        fail "the SDK's Swift is $swift, not the ${wanted%.*} .swift-version asks for"
    echo "package: building with Swift $swift"

    options=(-c release --static-swift-stdlib)
    # SwiftPM in the SDK sometimes crashes while it plans a build, before it compiles anything. A
    # build that crashed is tried again, up to three times in all; one that failed with an error
    # fails at once.
    build() {
        local output status attempt
        output=$(mktemp)
        for attempt in 1 2 3; do
            status=0
            swift build "${options[@]}" --product "$1" 2>&1 | tee "$output" || status=$?
            if [[ $status -eq 0 ]]; then
                rm -f "$output"
                return
            fi
            if [[ $status -le 128 ]] && ! grep -q '^\*\*\* Signal [0-9]' "$output"; then
                rm -f "$output"
                fail "swift build --product $1 failed"
            fi
            echo "package: swift build --product $1 crashed (try $attempt of 3)" >&2
        done
        rm -f "$output"
        fail "swift build --product $1 crashed three times"
    }
    echo "package: building $product in release"
    build "$product"
    for spec in "${extensions[@]}"; do build "${spec%%=*}"; done
    [[ ${#extensions[@]} -eq 0 ]] || build spar-sign
    bin=$(swift build "${options[@]}" --show-bin-path)

    install -Dm755 "$bin/$product" "/app/bin/$product"
    # Resource bundles: the page and renderer, and any other module's the product uses, which
    # SwiftPM's resource accessor looks for beside the executable. The build folder is shared and
    # keeps bundles of modules since renamed, so only those whose names the executable holds. The
    # graph inspector's renderer is only for debug builds.
    for resources in "$bin"/*.resources "$bin"/*.bundle; do
        [[ -d $resources ]] || continue
        module=$(basename "${resources%.*}")
        # The product's own bundle, if it still has one, holds its Assets folder, which nothing in
        # the executable names.
        if [[ $module == *"_$product" ]] ||
            grep -qaE "(^|[^A-Za-z0-9_])$module([^A-Za-z0-9_]|$)" "/app/bin/$product"; then
            cp -R "$resources" /app/bin/
        fi
    done
    # An app's Assets folder is in the product's target's source folder; the package carries it
    # beside the executable, or Image("name") draws nothing. Links in it are followed, so the
    # package holds no link to the build machine. An app that still declares it as a resource has
    # it in its bundle, as before.
    assets_source=$(scripts/assets-source.sh "$product")
    if [[ -n $assets_source ]]; then
        cp -RL "$assets_source" /app/bin/Assets
        echo "package: assets: $(find /app/bin/Assets -type f | wc -l | tr -d ' ') file(s) from $assets_source"
    elif compgen -G "/app/bin/*_$product.*/Assets" >/dev/null; then
        echo "package: assets: from the product's resource bundle (deprecated: move Assets out of resources, docs/packaging.md)"
    fi
    if ! compgen -G "/app/bin/Spar_SparNative.*" >/dev/null; then
        echo "package: the build folder, $bin, has no Spar_SparNative bundle; what .build has:" >&2
        find .build -name 'Spar_SparNative*' -maxdepth 6 >&2 || true
        fail "Spar's page and renderer weren't found"
    fi
    find /app/bin -path '*/plugins/devtools.js' -delete
    echo "package: resources: $(cd /app/bin && echo */ | tr -d /)"

    # Extensions: each a flat bundle of its manifest and its helper, signed after the build with
    # the publisher's key, which the app ships as extensions.pub (docs/extensions.md).
    for spec in "${extensions[@]}"; do
        helper=${spec%%=*}
        rest=${spec#*=}
        id=${rest%%:*}
        elements=${rest#*:}
        bundle="/app/lib/$product/extensions/$id.sparextension"
        install -Dm755 "$bin/$helper" "$bundle/$helper"
        printf '{"id":"%s","protocol":[9,9],"elements":["%s"],"executable":"%s"}' \
            "$id" "${elements//,/\",\"}" "$helper" >"$bundle/manifest.json"
    done
    [[ ${#extensions[@]} -eq 0 ]] || install -Dm755 "$bin/spar-sign" "$signer"

    # What the desktop knows the app by: its entry, its icon and its description, each named by
    # its identifier.
    install -d /app/share/applications /app/share/icons/hicolor/scalable/apps /app/share/metainfo
    cat >"/app/share/applications/$app_id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$name
Comment=$summary
Exec=$product
Icon=$app_id
Terminal=false
Categories=Utility;
StartupWMClass=$product
EOF
    python3 scripts/make-icon-svg.py "$glyph" "/app/share/icons/hicolor/scalable/apps/$app_id.svg" ||
        fail "the icon couldn't be drawn"
    xml() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
    cat >"/app/share/metainfo/$app_id.metainfo.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>$app_id</id>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>$(xml "$license")</project_license>
  <name>$(xml "$name")</name>
  <summary>$(xml "$summary")</summary>
  <developer id="dev.spar">
    <name>$(xml "$publisher")</name>
  </developer>
  <description>
    <p>$(xml "$description")</p>
  </description>
  <url type="homepage">$(xml "$homepage")</url>
  <launchable type="desktop-id">$app_id.desktop</launchable>
  <content_rating type="oars-1.1"/>
  <releases>
    <release version="$version" date="$(date -u +%Y-%m-%d)"/>
  </releases>
</component>
EOF
    desktop-file-validate "/app/share/applications/$app_id.desktop" ||
        fail "the desktop entry isn't valid"
    appstreamcli validate --no-net --explain "/app/share/metainfo/$app_id.metainfo.xml" ||
        fail "the AppStream description isn't valid"
    exit 0
fi

# Flathub's own flatpak-builder, which brings the AppStream and debugging tools it runs, or else
# the system's, whose tools may be too old for the GNOME runtime.
if flatpak info --user org.flatpak.Builder >/dev/null 2>&1 ||
    flatpak info --system org.flatpak.Builder >/dev/null 2>&1; then
    flatpak_builder=(flatpak run org.flatpak.Builder)
elif command -v flatpak-builder >/dev/null; then
    flatpak_builder=(flatpak-builder)
else
    fail "flatpak-builder isn't installed; flatpak install flathub org.flatpak.Builder"
fi

# Flathub's flatpak-builder installs the SDK through the session bus; a server or CI runner may
# have none.
if [[ -z ${DBUS_SESSION_BUS_ADDRESS:-} ]] && command -v dbus-run-session >/dev/null; then
    exec dbus-run-session -- "$repository/scripts/package-linux.sh" "${arguments[@]}"
fi

work="$repository/.build/flatpak"
build="$work/$product/build"
manifest="$work/$product/$app_id.json"
repo="$work/repo"
apps="$repository/.build/apps"
mkdir -p "$work/$product" "$apps"

permissions=(--socket=wayland --socket=fallback-x11 --share=ipc --device=dri)
# A MenuBarExtra is a StatusNotifierItem, which registers with org.kde.StatusNotifierWatcher on the
# session bus. The script can't tell whether the app declares one (it's built inside the SDK), and
# the permission costs an app without one nothing, so it's always given. The item can't own a
# well-known name in the sandbox, so it registers by its connection's unique name instead.
permissions+=(--talk-name=org.kde.StatusNotifierWatcher)
$network && permissions+=(--share=network)

# The manifest: one module, this repository without its build products, built by this script
# with --stage. Building needs the network for SwiftPM to fetch the package's dependencies.
python3 - "$manifest" "$app_id" "$product" "$gnome" "$repository" "$signer" "${arguments[@]}" \
    -- "${permissions[@]}" <<'EOF'
import json, sys
manifest, app_id, product, gnome, repository, signer, *rest = sys.argv[1:]
split = rest.index("--")
arguments, permissions = rest[:split], rest[split + 1:]
json.dump({
    "id": app_id,
    "runtime": "org.gnome.Platform",
    "runtime-version": gnome,
    "sdk": "org.gnome.Sdk",
    "sdk-extensions": ["org.freedesktop.Sdk.Extension.swift6"],
    "command": product,
    "finish-args": permissions,
    "build-options": {
        "append-path": "/usr/lib/sdk/swift6/usr/bin",
        "prepend-ld-library-path": "/usr/lib/sdk/swift6/usr/lib",
        "build-args": ["--share=network"],
    },
    "cleanup": [signer.removeprefix("/app")],
    "modules": [{
        "name": product,
        "buildsystem": "simple",
        "build-commands": [
            " ".join(["bash", "scripts/package-linux.sh", "--stage"]
                     + ["'" + a.replace("'", "'\\''") + "'" for a in arguments]),
        ],
        "sources": [{
            "type": "dir",
            "path": repository,
            "skip": [".build", ".git", ".swiftpm", "Renderer/node_modules", "Renderer/dist",
                     "Vendor/WebView2"],
        }],
    }],
}, open(manifest, "w"), indent=2)
EOF

builder=("${flatpak_builder[@]}" --user --install-deps-from=flathub --state-dir="$work/state")
# CI caches the runtimes; with this set, flatpak-builder installs only what is missing, so a warm
# cache needs no Flathub.
[[ -z ${SPAR_FLATPAK_NO_UPDATES:-} ]] || builder+=(--disable-updates)
echo "package: building $product in the GNOME $gnome SDK"
log="$work/$product/build.log"
"${builder[@]}" --force-clean --build-only "$build" "$manifest" 2>&1 | tee "$log" ||
    fail "flatpak-builder couldn't build $product"
swift=$(sed -n 's/^package: building with Swift //p' "$log" | tail -1)

# The extensions, signed in the built app with the publisher's key, which never enters the
# manifest or the build's cache.
if [[ ${#extensions[@]} -gt 0 ]]; then
    mkdir -p "$keys"
    keys=$(cd "$keys" && pwd)
    sign() { flatpak build --filesystem="$keys" "$build" "$signer" "$@"; }
    public_key=$(sign keys "$keys" | tail -1) || fail "spar-sign couldn't make or read the keys in $keys"
    printf '%s' "$public_key" >"$build/files/bin/extensions.pub"
    for spec in "${extensions[@]}"; do
        rest=${spec#*=}
        bundle="/app/lib/$product/extensions/${rest%%:*}.sparextension"
        sign sign "$bundle" "$keys/ed25519-private.key" || fail "spar-sign couldn't sign $bundle"
        sign verify "$bundle" "$public_key" >/dev/null ||
            fail "$bundle doesn't verify with the publisher's key"
    done
fi

"${builder[@]}" --finish-only --repo="$repo" "$build" "$manifest" ||
    fail "flatpak-builder couldn't finish $product"
flatpak build-bundle "$repo" "$apps/$product.flatpak" "$app_id" \
    --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo ||
    fail "the bundle couldn't be made"
cp "$build/files/share/icons/hicolor/scalable/apps/$app_id.svg" "$apps/$product-icon.svg"

executable_size=$(stat -c %s "$build/files/bin/$product")
# The debugging symbols go in a separate extension, which the bundle leaves out.
app_size=$(cd "$build/files" && du -sb --exclude=./lib/debug . | cut -f1)
bundle_size=$(stat -c %s "$apps/$product.flatpak")
echo "package: $apps/$product.flatpak (Swift $swift, executable $executable_size bytes, app $app_size bytes, bundle $bundle_size bytes)"
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    echo "| $product | $swift | $executable_size | $app_size | $bundle_size |" >>"$GITHUB_STEP_SUMMARY"
fi
