#!/usr/bin/env bash
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ $(uname -s)-$(uname -m) == Linux-x86_64 ]] || { echo 'Requires Linux x64.' >&2; exit 1; }
cache=${1:?Specify the download cache directory}
destination=${2:?Specify the extraction directory}
mkdir -p -- "$cache" "$destination"
python3 - "$here/devkitpro.linux-x64.lock.json" <<'PY' | while IFS=$'\t' read -r sha url; do
import json, sys
for entry in json.load(open(sys.argv[1], encoding="utf-8")):
    print(entry["sha256"], entry["url"], sep="\t")
PY
    archive="$cache/${url##*/}"
    if ! printf '%s  %s\n' "$sha" "$archive" | sha256sum --check --status; then
        partial=$(mktemp -- "$cache/download.XXXXXX")
        trap 'rm -f -- "$partial"' EXIT
        curl -fLsS --retry 3 "$url" -o "$partial"
        printf '%s  %s\n' "$sha" "$partial" | sha256sum --check --status
        mv -- "$partial" "$archive"
        trap - EXIT
    fi
    tar --no-same-owner --warning=no-unknown-keyword -xf "$archive" -C "$destination" opt
done
