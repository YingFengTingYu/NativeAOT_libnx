#!/usr/bin/env bash
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd -- "$here/../.." && pwd)"
cd -- "$root"
[[ $(uname -s)-$(uname -m) == Linux-x86_64 ]] || { echo 'Build on Linux x64.' >&2; exit 1; }
for tool in cmake ninja dotnet pwsh python3; do command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }; done
if [[ -z ${DEVKITPRO:-} ]]; then
    "$here/install-toolchain-linux.sh" "$root/artifacts/libnx/downloads" "$root/artifacts/libnx/tools"
    DEVKITPRO="$root/artifacts/libnx/tools/opt/devkitpro"
fi
DEVKITPRO="$(cd -- "$DEVKITPRO" && pwd)"
export DEVKITPRO DEVKITA64="$DEVKITPRO/devkitA64"
export LIBNX_BUILD_JOBS=${LIBNX_BUILD_JOBS:-4}
# These SDK projects use released .NET packs rather than runtime-internal Azure feeds.
export RestoreSources="${RestoreSources:-https://api.nuget.org/v3/index.json}"
bash "$here/build-runtime.sh"
bash "$here/generate-interop-list.sh"
jit="$root/artifacts/obj/libnx/jit"
cmake -S src/coreclr -B "$jit" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCLR_CMAKE_HOST_ARCH=x64 -DCLR_CMAKE_TARGET_ARCH=x64 -DCLR_CMAKE_TARGET_OS=linux \
    -DCLR_CROSS_COMPONENTS_BUILD=ON -DFEATURE_EVENT_TRACE=0 -DFEATURE_PERFTRACING=0 -DFEATURE_EVENTSOURCE_XPLAT=0
cmake --build "$jit" --parallel "$LIBNX_BUILD_JOBS" --target clrjit_universal_arm64_x64
pwsh -NoProfile -File "$here/stage.ps1" -DevkitPro "$DEVKITPRO" -LinkDevkitPro
dotnet run --project "$here/tests/Abi" -c Release
pwsh -NoProfile -File "$here/tests/check-link.ps1" -DevkitPro "$DEVKITPRO"
dotnet publish "$here/samples/Hello" -c Release -o "$root/artifacts/libnx/hello"
pwsh -NoProfile -File "$here/pack.ps1"
