# SD、RomFS 和文件视图

Windows x64 先安装或激活 libnx 工作负载。在仓库根目录执行以下命令。指定一个新的输出目录，脚本会保留两个 NRO、各自的 Eden 便携配置以及日志。

```powershell
./ports/libnx/tests/Storage/test.ps1 -EdenCli $eden -Output ./artifacts/storage-run
```

脚本从当前工作负载定位 devkitPro，先构建独立的 C 程序，随后用 `dotnet new libnx` 创建两文件项目，把这里的 `Program.cs` 和 `romfs` 放进项目，执行 `dotnet publish -c Release`。两个程序均会在独立的空白 SD 目录运行。原生对照用 nacptool 生成元数据，避免 Windows switch-tools 1.13.1 单独传递 `--romfsdir` 时忽略资源段。

在 Linux x64 激活工作负载后也可从一个空目录生成测试程序。把 `storage` 指向本目录。

```bash
dotnet new libnx -o "NX Storage"
cp -r "$storage/Program.cs" "$storage/romfs" "NX Storage/"
dotnet publish "NX Storage" -c Release -o out
```

将 `out/NX Storage.nro` 复制到 Windows，运行 `./ports/libnx/tests/run-eden.ps1 -EdenCli $eden -Nro './NX Storage.nro' -Expect 'NX.FS.MANAGED PASS exit=0' -WaitForExit`。仓库中另有 [ManagedHeap](../ManagedHeap) 压力测试，分别使用项目默认上限与 `-p:LibnxGcHeapHardLimitMiB=384` 发布。

## 已验证的范围

[客体日志、NRO 摘要和 Eden 退出状态](evidence/eden.txt)来自 Windows x64 上的 Eden v0.2.1、Vulkan。两个宿主的独立工作负载均从发布 ZIP 安装，Linux x64 使用 Ubuntu 24.04。两个包共用本次按锁定工具链重新交叉编译的目标运行库。宿主 JIT 沿用已核对 SHA-256 的 Windows preview.3 和 Linux preview.3-linux.1。真机未验证。

- 旧版在 `DriveInfo.GetDrives` 缺少静态导入，首次调用失败。新版可以列出 SD 根目录、读取容量，在程序显式挂载 RomFS 后列出只读驱动器，卸载后不再列出。RomFS 不提供可写空间信息。Eden 的 SD 容量为模拟值。
- 原生 newlib 的 `mkdtemp` 返回 ENOSYS。以 mkdir 和独占创建为基础，四个托管任务并发创建并清理共 64 个临时目录和文件，检查了中文前缀、内容和独占性。
- 只读和写时复制文件视图会将整个请求区间读入独立内存，文件后续更新不会反映在已创建的视图中。测试包括非页对齐起点、流位置保持、私有写入与 Flush 隔离、共享写入拒绝及关闭后的原文件校验。大文件请分段处理。
- Eden 中原生时间戳有效位为 0。按路径和按句柄修改文件时间都会明确失败。
