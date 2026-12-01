#!/bin/bash
# Packages a Spar example as a signed macOS app: `.build/apps/<Product>.app`.
#
#   scripts/package-macos.sh <Product> [options]
#
#   --name <display name>      The app's name in the menu bar and Finder (default: the product).
#   --bundle-id <id>           CFBundleIdentifier (default: dev.spar.examples.<Product>).
#   --version <x.y.z>          CFBundleShortVersionString (default: 1.0.0).
#   --build <n>                CFBundleVersion, which Sparkle compares (default: the number of
#                              commits).
#   --symbol <SF Symbol>       The icon's symbol (default: app.dashed).
#   --extension <Product>=<id>:<element>[,<element>...]
#                              Builds an extension's helper and ships it in Contents/PlugIns.
#   --developer-id             Signs with a Developer ID Application identity, for distribution;
#                              without one, the step is reported as blocked and the script fails.
#   --notarize <profile>       Notarizes with `notarytool`'s keychain profile and staples the
#                              ticket; needs --developer-id.
#   --feed <url> --ed-key <public key>
#                              Sparkle's appcast URL and EdDSA public key, for an app that uses
#                              SparUpdates.
#
# Without --developer-id the app is signed with the Mac's Apple Development identity, found by
# its team and never hard-coded, which is enough to run it here and for its extension helpers to
# pass the team check; with no identity at all it is signed ad hoc and runs no extensions.
# See docs/packaging.md.

set -euo pipefail

cd "$(dirname "$0")/.."
repository=$(pwd)

fail() {
    echo "package: $*" >&2
    exit 1
}

[[ $# -ge 1 ]] || fail "usage: scripts/package-macos.sh <Product> [options]"
product=$1
shift
name=$product
bundle_id="dev.spar.examples.$product"
version=1.0.0
build=""
symbol=app.dashed
extensions=()
developer_id=false
notarize_profile=""
feed=""
ed_key=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --name) name=$2; shift 2 ;;
        --bundle-id) bundle_id=$2; shift 2 ;;
        --version) version=$2; shift 2 ;;
        --build) build=$2; shift 2 ;;
        --symbol) symbol=$2; shift 2 ;;
        --extension) extensions+=("$2"); shift 2 ;;
        --developer-id) developer_id=true; shift ;;
        --notarize) notarize_profile=$2; shift 2 ;;
        --feed) feed=$2; shift 2 ;;
        --ed-key) ed_key=$2; shift 2 ;;
        *) fail "unknown option $1" ;;
    esac
done
if [[ -n $notarize_profile && $developer_id == false ]]; then
    fail "--notarize needs --developer-id: Apple notarizes only Developer ID signatures"
fi

# The identity: a Developer ID for distribution, else the Mac's Apple Development identity.
# Each is named by its certificate's SHA-1 hash: a keychain can hold two with the same name,
# such as a renewed certificate, and codesign refuses a name that matches both.
identities=$(security find-identity -v -p codesigning)
pick() {
    grep "\"$1: " <<<"$identities" | head -1 | sed -E 's/^ *[0-9]+\) ([0-9A-F]{40}) "(.*)"$/\1 \2/' || true
}
if [[ $developer_id == true ]]; then
    picked=$(pick "Developer ID Application")
    [[ -n $picked ]] || fail "blocked: no Developer ID Application identity in the keychain; see docs/packaging.md"
else
    picked=$(pick "Apple Development")
fi
hash=${picked%% *}
identity=${picked#* }
signing=${hash:--}
[[ $signing == - ]] && echo "package: no Apple Development identity; signing ad hoc, so the app runs no extensions"

echo "package: building $product in release"
swift build -c release --product "$product" >/dev/null
for extension in ${extensions[@]+"${extensions[@]}"}; do
    swift build -c release --product "${extension%%=*}" >/dev/null
done
bin=$(swift build -c release --show-bin-path)

app="$repository/.build/apps/$product.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/PlugIns"
cp "$bin/$product" "$app/Contents/MacOS/$product"

# Resource bundles: the page and renderer, and any other module's the product uses. The build
# folder is shared and keeps bundles of modules since renamed, so only those whose names the
# executable holds, as SwiftPM's resource accessor embeds them. The graph inspector's renderer is
# only for debug builds.
for bundle in "$bin"/*.bundle; do
    [[ -e $bundle ]] || continue
    name=$(basename "$bundle" .bundle)
    # The product's own bundle, if it still has one, holds its Assets folder, which nothing in the
    # executable names.
    if [[ $name == *"_$product" ]] ||
        strings "$bin/$product" | grep -qE "(^|[^A-Za-z0-9_])$name([^A-Za-z0-9_]|$)"; then
        cp -R "$bundle" "$app/Contents/Resources/"
    fi
done
# An app's Assets folder is served at app://spar/assets/. It is in the product's target's source
# folder, not in a resource bundle; links in it are followed, so the app holds no link to this
# machine. An app that still declares it as a resource has it in its bundle, as before.
assets_source=$(scripts/assets-source.sh "$product")
if [[ -n $assets_source ]]; then
    cp -RL "$assets_source" "$app/Contents/Resources/Assets"
    echo "package: assets: $(find "$app/Contents/Resources/Assets" -type f | wc -l | tr -d ' ') file(s) from $assets_source"
elif compgen -G "$app/Contents/Resources/*_$product.bundle/Assets" >/dev/null ||
    compgen -G "$app/Contents/Resources/*_$product.bundle/Contents/Resources/Assets" >/dev/null; then
    echo "package: assets: from the product's resource bundle (deprecated: move Assets out of resources, docs/packaging.md)"
fi
find "$app/Contents/Resources" -path "*/Web/plugins/devtools.js" -delete

# Frameworks the product links, such as Sparkle, which SwiftPM leaves next to the binary; the
# build folder is shared, so only those the executable names.
linked=$(otool -L "$bin/$product" | sed -n 's|.*@rpath/\([^/]*\.framework\)/.*|\1|p')
for name in $linked; do
    framework="$bin/$name"
    [[ -e $framework ]] || fail "$product links $name, which isn't in $bin"
    mkdir -p "$app/Contents/Frameworks"
    cp -R "$framework" "$app/Contents/Frameworks/"
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/$product" 2>/dev/null || true
done

# Extension helpers, each a bundle: the helper in Contents/MacOS and its manifest in
# Contents/Resources, so the bundle's signature covers both (docs/extensions.md).
for extension in ${extensions[@]+"${extensions[@]}"}; do
    helper=${extension%%=*}
    spec=${extension#*=}
    id=${spec%%:*}
    elements=${spec#*:}
    folder="$app/Contents/PlugIns/$id.sparextension"
    mkdir -p "$folder/Contents/MacOS" "$folder/Contents/Resources"
    cp "$bin/$helper" "$folder/Contents/MacOS/$helper"
    element_list=$(sed -E 's/([^,]+)/"\1"/g' <<<"$elements")
    printf '{ "id": "%s", "protocol": [4, 4], "elements": [%s], "executable": "%s" }\n' \
        "$id" "$element_list" "$helper" >"$folder/Contents/Resources/manifest.json"
    cat >"$folder/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$helper</string>
  <key>CFBundleIdentifier</key><string>$bundle_id.extension.$id</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$id</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
</dict>
</plist>
PLIST
done
rmdir "$app/Contents/PlugIns" 2>/dev/null || true

# The icon: the symbol, white on the accent color, drawn at every size.
iconset=$(mktemp -d)/AppIcon.iconset
swift scripts/make-icon.swift "$symbol" "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

build=${build:-$(git rev-list --count HEAD)}
updates=""
if [[ -n $feed ]]; then
    [[ -n $ed_key ]] || fail "--feed needs --ed-key, Sparkle's EdDSA public key"
    updates="  <key>SUFeedURL</key><string>$feed</string>
  <key>SUPublicEDKey</key><string>$ed_key</string>
  <key>SUEnableAutomaticChecks</key><false/>"
fi
cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$product</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
$updates
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null

# Sign from the inside out, with the hardened runtime; a timestamp only for distribution.
sign() {
    local options=(--force --options runtime --sign "$signing")
    [[ $developer_id == true ]] && options+=(--timestamp)
    codesign "${options[@]}" "$@"
}
if [[ -d "$app/Contents/Frameworks" ]]; then
    for framework in "$app/Contents/Frameworks"/*.framework; do
        # Sparkle's helpers and XPC services are signed before the framework that holds them.
        find "$framework" \( -name "*.xpc" -o -name "*.app" \) -prune -print0 2>/dev/null |
            while IFS= read -r -d '' nested; do sign "$nested"; done
        find "$framework" -path "*/Autoupdate" -type f -print0 2>/dev/null |
            while IFS= read -r -d '' nested; do sign "$nested"; done
        sign "$framework"
    done
fi
for extension in "$app"/Contents/PlugIns/*.sparextension; do
    [[ -d $extension ]] && sign "$extension"
done
sign "$app"
codesign --verify --deep --strict "$app"
echo "package: signed with ${identity:-an ad hoc signature}"

if [[ -n $notarize_profile ]]; then
    archive=$(mktemp -d)/$product.zip
    ditto -c -k --keepParent "$app" "$archive"
    xcrun notarytool submit "$archive" --keychain-profile "$notarize_profile" --wait
    xcrun stapler staple "$app"
    echo "package: notarized and stapled"
elif [[ $developer_id == false ]]; then
    echo "package: not notarized: distribution needs --developer-id and --notarize (blocked until a Developer ID is set up)"
fi

# Record the sizes: the executable, the resources and frameworks, and the whole app.
executable=$(stat -f %z "$app/Contents/MacOS/$product")
total=$(du -sk "$app" | cut -f1)
python3 - "$repository/Examples/desktop-size.json" "$product" "$executable" "$((total * 1024))" <<'PY'
import json, sys
path, product, executable, total = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
try:
    data = json.load(open(path))
except FileNotFoundError:
    data = {}
data.setdefault("description", "Each packaged example's size in bytes, recorded by scripts/package-macos.sh: its release executable, and the whole app on disk. Recorded, not budgeted.")
data.setdefault("apps", {})[product] = {"executable": executable, "app": total}
open(path, "w").write(json.dumps(data, indent=2) + "\n")
PY
echo "package: $app (executable $executable bytes, app $((total * 1024)) bytes on disk)"
