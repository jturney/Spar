#!/bin/bash
# Prints the `Assets` folder in a product's target's source folder, as an absolute path, or
# nothing if the product has none. The packaging scripts copy it into the package (an app keeps
# its images there and excludes them from SwiftPM's resources, docs/packaging.md).
#
#   scripts/assets-source.sh <Product>

set -euo pipefail
cd "$(dirname "$0")/.."

[[ $# -eq 1 ]] || {
    echo "usage: scripts/assets-source.sh <Product>" >&2
    exit 2
}

swift package describe --type json 2>/dev/null | python3 -I -c '
import json, os, sys

product = sys.argv[1]
package = json.load(sys.stdin)
names = [name for p in package["products"] if p["name"] == product for name in p["targets"]]
for target in package["targets"]:
    if target["name"] in names:
        folder = os.path.join(package["path"], target["path"], "Assets")
        if os.path.isdir(folder):
            print(folder)
            break
' "$1"
