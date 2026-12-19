# .NET 11 NativeAOT for libnx

在 Windows x64 或 Linux x64 上用 C# 开发 Switch 自制程序。安装本地工作负载后，项目使用标准的 `Microsoft.NET.Sdk`，目标框架为 `net11.0-libnx`。模板自带控制台、手柄和退出示例。客户端无需引用本仓库、编写 C 代码或声明 P/Invoke。

本项目是社区移植，基于 [dotnet/runtime release/11.0](https://github.com/dotnet/runtime/commit/81b3306e17ccc2f3f29c7ffa492fa03a46fca299)。原账号在同一 fork 网络里已有 [NativeAOT_libnx_old](https://github.com/YingFengTingYu/NativeAOT_libnx_old)，这里通过 Git 导入上游完整提交历史并迁移旧版 PAL。GitHub 将本仓库显示为独立仓库。

## 安装 libnx 工作负载

需要 Windows x64、PowerShell 7、.NET SDK 11.0.1xx x64 和支持 zstd 的 tar.exe。本文验证使用 11.0.101。首次安装下载带 SHA-256 校验的预编译工作负载和锁定版本的 devkitPro，首次还原需要 NuGet.org 或已有缓存。开发应用无需 Docker。

### 安装到本机的系统 SDK

从 [11.0.1-preview.4](https://github.com/YingFengTingYu/NativeAOT_libnx/releases/tag/v11.0.1-preview.4) 下载 [install-libnx.ps1](https://github.com/YingFengTingYu/NativeAOT_libnx/releases/download/v11.0.1-preview.4/install-libnx.ps1) 和 [脚本校验文件](https://github.com/YingFengTingYu/NativeAOT_libnx/releases/download/v11.0.1-preview.4/install-libnx.ps1.sha256)。在下载目录打开管理员 PowerShell 7，校验并安装。脚本会自动下载并验证 ZIP。

```powershell
if ((Get-FileHash ./install-libnx.ps1).Hash -ne ((Get-Content ./install-libnx.ps1.sha256 -Raw) -split '\s+')[0]) {
    throw 'Installer SHA-256 mismatch'
}
./install-libnx.ps1 -System
```

也可从源码仓库根目录运行 `./ports/libnx/install-libnx.ps1 -System`。已解压 preview.4 的 Windows ZIP 时，可以在解压目录中直接执行 `./install-workload.ps1 -System`。压缩包中的脚本读取同目录的工作负载，安装时另行校验和获取锁定版本的 devkitPro。

系统模式面向通过 Visual Studio 或 MSI 安装在 `C:\Program Files\dotnet` 的 .NET 11.0.1xx x64。它在 `sdk-manifests/11.0.100`、`packs` 和 `template-packs` 下添加 libnx，并在 Windows 的独立工作负载列表中登记 `libnx`。它保留现有安装器类型及其他工作负载，不修改 PATH。重新打开普通终端即可使用。已有的独立 CLI 会话仍使用自己的 SDK。

```powershell
(Get-Command dotnet).Source
dotnet workload list
dotnet new libnx -o MyGame
dotnet publish ./MyGame -c Release -o ./out
```

系统模式由本脚本维护。安装同一版本可重复执行。更换版本时先在管理员终端用下载的 `./install-libnx.ps1 -System -Uninstall` 移除，再运行新版本的安装脚本。卸载仅处理该脚本管理的 libnx 组件。请勿通过 Visual Studio 或 `dotnet workload repair` 维护这些社区包。

### 独立 CLI 和 CI

未指定 `-System` 时沿用独立安装。指定空目录，无需管理员权限。已安装系统版 libnx 的机器也可以使用独立版。

```powershell
./ports/libnx/install-libnx.ps1 -Root D:/libnx/dotnet
. D:/libnx/dotnet/activate.ps1
dotnet workload list
dotnet new libnx -o MyGame
dotnet publish ./MyGame -c Release -o ./out
```

CI 也可下载 [预编译 ZIP 及校验文件](https://github.com/YingFengTingYu/NativeAOT_libnx/releases/tag/v11.0.1-preview.4)，固定校验值并运行解压目录的安装脚本。

```powershell
$zip = './NativeAOT.Libnx.Workload.win-x64.zip'
if ((Get-FileHash $zip).Hash -ne ((Get-Content "$zip.sha256" -Raw) -split '\s+')[0]) { throw 'SHA-256 mismatch' }
Expand-Archive $zip -DestinationPath ./libnx-kit
./libnx-kit/install-workload.ps1 -Root D:/libnx/dotnet
. D:/libnx/dotnet/activate.ps1
```

独立安装复制专用 CLI，在该目录注册 [workload manifest](workload/WorkloadManifest.json) 并运行本地 `dotnet workload install libnx --skip-manifest-update`。激活脚本只影响当前 PowerShell 进程。独立 CLI 仅包含 .NET 11，会在尚未配置时设置 `DOTNET_ROLL_FORWARD=Major`，让 .NET 10 资源构建工具也能启动。新窗口先运行 `. D:/libnx/dotnet/activate.ps1`。

以上两种方式都可以生成内嵌图标、元数据和可选 RomFS 的 `out/MyGame.nro`。只需复制 NRO。模板在控制台显示消息，按手柄 + 退出。

### 项目文件

```xml
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net11.0-libnx</TargetFramework>
    <OutputType>Exe</OutputType>
    <LibnxTitle>MyGame</LibnxTitle>
    <LibnxAuthor>Example</LibnxAuthor>
    <LibnxVersion>1.0.0</LibnxVersion>
  </PropertyGroup>
</Project>
```

[自动导入](workload/WorkloadManifest.targets)设置默认平台版本 4.12，引用 `Libnx.dll` 并注入 NativeAOT 发布目标。已有项目可以继续像 [Hello.csproj](samples/Hello/Hello.csproj) 一样显式导入已准备好的 `Sdk/Sdk.props`。若显式导入在先，工作负载会跳过重复导入。

| MSBuild 属性 | 用途 |
| --- | --- |
| `LibnxFormat` | 默认 `Nro`，也支持选择 `Nsp` 打包路径 |
| `LibnxIcon` | 可选 JPEG 图标路径 |
| `LibnxRomFs` | 默认嵌入项目下存在的 `romfs` 目录 |
| `LibnxGcRegionSizeMiB` | 默认 512，设置 `System.GC.RegionRange`，即整个 GC 堆保留的虚拟地址范围（MiB） |
| `LibnxGcHeapHardLimitMiB` | 可选，设置 `System.GC.HeapHardLimit`，限制 GC 堆及其记账结构的提交量（MiB），不能超过地址范围 |
| `LibnxWindEngine` | 仅供旧版 WindEngine C 宿主兼容。新项目使用普通 C# Main，保持此项为空 |
| `WindSwitchApplicationId`、`WindSwitchUserSaveBytes`、`WindSwitchUserSaveJournalBytes` | NSP 的应用 ID、存档和日志容量。容量为 16 KiB 的正整数倍 |
| `WindSwitchNspPacker`、`WindSwitchKeysPath` | 可选 NSP 路径所需的本机 hacBrewPack 和自有密钥文件。密钥保留在资源目录和版本控制之外 |

NRO 可直接构建，不需要密钥。当前验证覆盖 NRO。NSP 仅做参数和本地依赖检查，尚未验证生成、安装或启动。真机测试待进行。

### 调整托管堆

可以在应用的 `.csproj` 中分别设置这两项，或在发布时用同名 `-p:` 参数覆盖。数值使用十进制正整数，发布后生效。

```xml
<PropertyGroup>
  <LibnxGcRegionSizeMiB>1024</LibnxGcRegionSizeMiB>
  <LibnxGcHeapHardLimitMiB>768</LibnxGcHeapHardLimitMiB>
</PropertyGroup>
```

上例为 GC 保留 1 GiB 虚拟地址，按需提交，最多提交 768 MiB。无需提前分配 1 GiB 物理内存。省略第二项时由运行时决定提交上限。GC 配额不涵盖图形资源、其他原生分配、线程栈和系统开销。地址范围还受系统连续虚拟地址空间限制。请根据目标设备可用内存和实际峰值留出余量。

[托管堆测试](tests/ManagedHeap)在每轮写入并校验 80 个 8 MiB 数组，回收后重复一次。在 Eden 上已验证上述配置通过，覆盖为 384 MiB 的测试程序在达到限制后捕获了 `OutOfMemoryException`。

## 文件和存储

preview.4 支持枚举已挂载的 SD 根目录和 RomFS，查询 SD 容量，使用 `Path.GetTempFileName()`、`Directory.CreateTempSubdirectory()` 以及只读或写时复制的 `MemoryMappedFile` 文件视图。视图在创建时读入快照并占用相应内存，不能用作多个写入者的共享映射。共享写视图、RomFS 容量及文件时间设置会报错。详见[原生对照与两种宿主的模拟器验证](tests/Storage)。

## 绑定范围和 ABI

使用 `using static Libnx.Nx;`，示例见 [Program.cs](samples/Hello/Program.cs)。绑定保留原始函数名、枚举、联合体、结构体、位域、内联数组、指针和回调。字符串按 C 接口使用以零结尾的字节序列，原生 bool 为 1 字节。指针的所有权、固定和回调生命周期由调用方管理。原生服务仍要求正确初始化、权限和固件版本。

* [api.tsv](api.tsv) 记录头文件、函数名、实际入口和 C 签名。生成器检查 libnx 4.12.0 的全部 175 个 `switch/` 头文件，涵盖 3954 个 Switch 函数和 55 个兼容网络接口。234 个静态内联函数通过 SDK 内部的 C 桥调用。
* 同时提供 3 个外部变量的地址访问器、112 个宏常量、结果码、颜色、手柄、等待及 IPC 辅助函数。C 预处理器的类型检测、编译属性和代码生成指令不作为运行时 API。
* 该版本声明 `nfpFormat`，归档实际导出 `nfcFormat`。生成器显式映射。兼容层 `netdb.h` 的 `endhostent`、`endnetent`、`endprotoent`、`endservent`、`setservent` 在 libnx 与 newlib 中没有实现，未提供伪造的入口。
* [链接测试](tests/check-link.ps1)要求每个函数和变量访问器均有 ARM64 定义。[ABI 测试](tests/Abi)核对 5590 项大小与偏移，另测位域和宏。这些检查不能证明每项设备服务均已在硬件上执行。

## 从源码构建

维护者需要 Docker Desktop（Linux 容器）、Visual Studio C++ x64 工具、CMake、Ninja 和支持 zstd 的 tar。应用开发者使用已经生成的工作负载即可。在仓库根目录执行以下命令。

```powershell
./ports/libnx/build-windows.ps1
./ports/libnx/install-workload.ps1
. ./artifacts/libnx/dotnet/activate.ps1
```

[构建脚本](build-windows.ps1)校验 [工具链 SHA-256](devkitpro.lock.json)，通过固定基础镜像编译 ARM64 库，在 Windows 编译交叉 JIT，再运行 ABI 和链接检查，发布独立 Hello，最后打包。可以用 `-DevkitPro D:/path/to/devkitpro` 指向已准备好的匹配版本。Docker 仅用于构建 SDK 中的原生运行时。Windows 发布在本机完成。

* `artifacts/libnx/sdk` 供源码开发期间显式导入。
* `artifacts/libnx/packages` 包含本地 SDK 和模板 NuGet 包。
* `artifacts/libnx/NativeAOT.Libnx.Workload.win-x64.zip` 包含两个包、manifest 和独立安装脚本。此包供本地开发，工具链各组件保留各自许可。
* 执行 `./ports/libnx/pack.ps1 -ForRelease` 在 `artifacts/libnx/release` 生成公开发行的 ZIP、自动固定版本及哈希的独立下载脚本 `install-libnx.ps1` 和两者的 SHA-256 文件。它保留已编译的运行时、交叉 JIT、绑定和模板，安装时根据 `devkitpro.lock.json` 获取工具链，支持用 `-ToolchainCache` 指定下载缓存。
* `artifacts/libnx/hello/Hello.nro` 用于验证显式导入。

更新 libnx 时，安装 Python 3.10+ 及 `libclang==18.1.1`，将 `CLANG_INCLUDE` 指向 Clang 内建头文件目录，将 `DEVKITPRO` 指向 devkitPro 根目录。运行 `python ports/libnx/generate.py` 后核对清单、类型和内联桥的变更，并重新执行链接和 ABI 测试。

## Linux x64 预览

可直接从 [preview.4 发布页](https://github.com/YingFengTingYu/NativeAOT_libnx/releases/tag/v11.0.1-preview.4) 下载 `NativeAOT.Libnx.Workload.linux-x64.zip` 和同名 `.sha256` 校验文件，按下方独立 CLI 步骤安装。

Linux 使用同一个项目模板和 libnx 4.12.0 绑定，但需要 Linux 版 host JIT 和 devkitPro。不能把 Windows 的 ZIP 安装到 Linux。当前 Linux 路径只提供独立 CLI 安装，不改发行版或系统 .NET 的 workload，不需要 Docker。

构建工作负载需要 Linux x64、.NET SDK 11.0.1xx（与 Windows 一样）、PowerShell 7（`pwsh`，用于共用的链接和打包脚本）、GCC/G++、CMake、Ninja、Python 3、curl、GNU tar、zstd。建议从仓库根目录操作：

```bash
LIBNX_BUILD_JOBS=4 ./ports/libnx/build-linux.sh
```

不指定 `DEVKITPRO` 时，构建器下载并校验 [Linux 工具链锁定表](devkitpro.linux-x64.lock.json) 中的包。已有匹配版本的工具链可用 `DEVKITPRO=/path/to/devkitpro`。SDK 中的运行时和 x64 host JIT 从本仓库构建，不使用 Windows 二进制或未修改的上游 JIT。托管依赖默认从 NuGet.org 还原；离线构建可以把 `RestoreSources` 指向包含 .NET 11.0.1 编译及运行时包的本地 feed。

Linux 包为 `artifacts/libnx/NativeAOT.Libnx.Workload.linux-x64.zip`。在有 .NET SDK 11.0.1xx、PowerShell 7、Python 3、curl、GNU tar 和 zstd 的 Linux x64 主机解压后：

```bash
./install-workload-linux.sh "$HOME/libnx-dotnet" "$HOME/.cache/libnx-devkitpro"
source "$HOME/libnx-dotnet/activate.sh"
dotnet workload list
dotnet new libnx -o MyGame
dotnet publish MyGame -c Release -o out
```

如果解压工具没保留脚本执行位，用 `bash ./install-workload-linux.sh ...`。安装目录必须为空；卸载只需删除独立 CLI 目录。可复用已下载且通过校验的 devkitPro 包；安装时解包原始 tar 文件，以保留 Linux 的执行位及符号链接。生成的 `out/MyGame.nro` 与 Windows 使用同一套 guest ABI。Linux NSP、模拟器与真机运行不属于此处的发布验证。

已在 Debian 13 x64、.NET SDK 11.0.101 验证 ABI、ARM64 符号链接、Hello 发布和独立安装。以下冒烟测试需 `unzip`；它从带空格的独立目录新建项目，发布并核对 NRO 和 RomFS：

```bash
./ports/libnx/tests/check-linux-workload.sh artifacts/libnx/NativeAOT.Libnx.Workload.linux-x64.zip
```

## 模拟器验证

下例使用本机 Eden CLI 0.2.1，测试脚本创建独立便携配置，使用 GCC 编译的 Eden 宿主并选择 Vulkan 渲染器，按顺序检查客体日志。GCC 在此指模拟器的构建版本，游戏 NRO 的渲染后端单独选择。它只结束本次启动的进程。模拟器不随 SDK 分发。

```powershell
./ports/libnx/tests/run-eden.ps1 -EdenCli D:/Eden/eden-cli.exe -Nro ./artifacts/libnx/hello/Hello.nro
dotnet publish ./ports/libnx/tests/ManagedHeap -c Release -o ./artifacts/libnx/heap
./ports/libnx/tests/run-eden.ps1 -EdenCli D:/Eden/eden-cli.exe -Nro ./artifacts/libnx/heap/ManagedHeap.nro -Expect @('[libnx] managed heap limit 805306368', '[libnx] managed heap pass 2')
dotnet publish ./ports/libnx/tests/ManagedHeap -c Release -p:LibnxGcHeapHardLimitMiB=384 -o ./artifacts/libnx/limited
./ports/libnx/tests/run-eden.ps1 -EdenCli D:/Eden/eden-cli.exe -Nro ./artifacts/libnx/limited/ManagedHeap.nro -Expect @('[libnx] managed heap limit 402653184', '[libnx] expected limit reached')
```

已在 Eden 中验证 C# 入口和双人赛车回放。游戏客体使用 OpenGL 4.3 和已有的精灵光照采样路径。启用离屏特效时 Eden 0.2.1 在片头后退出。即使回放正常完成，Eden 也可能报告 Maxwell 着色器解码告警。该现象不能用于判定真实硬件上的 Deko3D 行为。

## 运行时边界

此工作负载复用 .NET 11.0.1 的 Linux ARM64 托管参考及编译包，内部 RID 因而显示为 `linux-arm64`。交叉 JIT 为 libnx 启用循环 GC 轮询，关闭内联 TLS，最终链接使用 libnx PAL、静态库和 Switch 链接脚本。使用工作站 GC、非并发回收和 Invariant Globalization。仅支持静态链接。Unix 文件系统、网络和加密 PAL 是子集，不能假定任意 Linux 原生库或所有 .NET API 都可用。

上游运行时许可见 [LICENSE.TXT](../../LICENSE.TXT) 和 [第三方声明](../../THIRD-PARTY-NOTICES.TXT)。libnx 许可见 [LICENSE.libnx.md](LICENSE.libnx.md)。
