#!/usr/bin/env bash
# Install the zip into an empty private CLI and publish from outside the checkout.
set -euo pipefail
archive=$(realpath -- "${1:?Usage: check-linux-workload.sh WORKLOAD_ZIP [DOWNLOAD_CACHE]}")
cache=${2:-"$(dirname -- "$archive")/downloads"}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
(cd -- "$(dirname -- "$archive")" && sha256sum --check -- "$(basename -- "$archive").sha256")
unzip -q -- "$archive" -d "$work/kit"
bash "$work/kit/install-workload-linux.sh" "$work/dotnet home" "$cache"
source "$work/dotnet home/activate.sh"
cd -- "$work"
dotnet workload list | grep -E '^libnx[[:space:]]'
dotnet new libnx -o "My Game"
mkdir "My Game/romfs"
printf '%s\n' libnx-linux > "My Game/romfs/probe.txt"
dotnet publish "My Game" -c Release -o "$work/output"
python3 - "$work/output/My Game.nro" <<'PY'
import pathlib, struct, sys
data = pathlib.Path(sys.argv[1]).read_bytes()
assert data[0x10:0x14] == b"NRO0"
size, = struct.unpack_from("<I", data, 0x18)
assert data[size:size + 4] == b"ASET"
romfs_offset, romfs_size = struct.unpack_from("<QQ", data, size + 40)
assert romfs_size and size + romfs_offset + romfs_size <= len(data)
assert b"libnx-linux\n" in data[size + romfs_offset:size + romfs_offset + romfs_size]
print(f"NRO + RomFS verified: {len(data)} bytes")
PY
