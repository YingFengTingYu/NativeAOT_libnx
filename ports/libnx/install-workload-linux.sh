#!/usr/bin/env bash
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ $(uname -s)-$(uname -m) == Linux-x86_64 ]] || { echo 'Requires Linux x64.' >&2; exit 1; }
root=${1:?Usage: install-workload-linux.sh EMPTY_DIRECTORY [DOWNLOAD_CACHE]}
command -v pwsh >/dev/null || { echo 'Install PowerShell 7 (pwsh) for the libnx linker and packager.' >&2; exit 1; }
bundle=$here
[[ -d "$bundle/packages" ]] || bundle="$here/../../artifacts/libnx"
feed="$(cd -- "$bundle/packages" && pwd)"
command -v dotnet >/dev/null || { echo 'Install .NET SDK 11.0.1xx for Linux x64.' >&2; exit 1; }
sdk_root="$(dirname -- "$(readlink -f -- "$(command -v dotnet)")")"
sdk="$(find "$sdk_root/sdk" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | awk '/^11\.0\.1[0-9][0-9]$/' | sort -V | tail -1)"
runtime="$(find "$sdk_root/shared/Microsoft.NETCore.App" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | awk '/^11\.0\.[0-9]+$/' | sort -V | tail -1)"
[[ -n $sdk && -n $runtime ]] || { echo 'Install .NET SDK 11.0.1xx for Linux x64.' >&2; exit 1; }
manifest="$here/workload/WorkloadManifest.json"
read -r manifest_version pack_version < <(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["version"], m["packs"]["NativeAOT.Libnx.Sdk"]["version"])' "$manifest")
for pack in NativeAOT.Libnx.Sdk NativeAOT.Libnx.Templates; do
    [[ -f "$feed/$pack.$pack_version.nupkg" ]] || { echo "Missing $pack.$pack_version.nupkg" >&2; exit 1; }
done
mkdir -p -- "$root"
root="$(cd -- "$root" && pwd)"
[[ -z $(find "$root" -mindepth 1 -maxdepth 1 -print -quit) ]] || { echo "Choose an empty directory: $root" >&2; exit 1; }
cli_cache=${2:-"$bundle/downloads"}
cp -a -- "$sdk_root/dotnet" "$sdk_root/LICENSE.txt" "$sdk_root/ThirdPartyNotices.txt" "$root"
for path in "sdk/$sdk" "host/fxr/$runtime" "shared/Microsoft.NETCore.App/$runtime" \
    "shared/Microsoft.AspNetCore.App/$runtime" "templates/$runtime" "packs/Microsoft.NETCore.App.Ref/$runtime" \
    "packs/Microsoft.NETCore.App.Host.linux-x64/$runtime" "packs/Microsoft.AspNetCore.App.Ref/$runtime" \
    "packs/NETStandard.Library.Ref/2.1.0"; do
    if [[ -d "$sdk_root/$path" ]]; then
        mkdir -p -- "$root/${path%/*}"
        cp -a -- "$sdk_root/$path" "$root/$path"
    fi
done
manifests=sdk-manifests/11.0.100
dest="$root/$manifests/nativeaot.libnx/$manifest_version"
mkdir -p -- "$dest"
for path in "$sdk_root/$manifests/"*/; do
    [[ -d $path && ${path%/} != */nativeaot.libnx ]] && cp -a -- "$path" "$root/$manifests/"
done
cp -- "$here/workload/"WorkloadManifest.* "$dest/"
cat > "$root/activate.sh" <<'ACTIVATE'
export DOTNET_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export DOTNET_ROOT_X64="$DOTNET_ROOT"
export DOTNET_CLI_HOME="$DOTNET_ROOT/.cli-home"
export DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE=true DOTNET_GENERATE_ASPNET_CERTIFICATE=false
export DOTNET_ROLL_FORWARD="${DOTNET_ROLL_FORWARD:-Major}"
export PATH="$DOTNET_ROOT:$PATH"
ACTIVATE
source "$root/activate.sh"
(cd -- "$root" && "$root/dotnet" workload install libnx --skip-manifest-update --source "$feed")
sdk_pack="$root/packs/NativeAOT.Libnx.Sdk/$pack_version"
[[ -f "$sdk_pack/Sdk/Sdk.props" ]]
"$here/install-toolchain-linux.sh" "$cli_cache" "$root/libnx-toolchain"
ln -s -- "../../../libnx-toolchain/opt/devkitpro" "$sdk_pack/devkitpro"
printf 'Activate with: source %q\n' "$root/activate.sh"
