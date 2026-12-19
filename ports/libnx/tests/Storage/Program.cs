// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
using System;
using System.Collections.Concurrent;
using System.IO;
using System.IO.MemoryMappedFiles;
using System.Threading.Tasks;

static void Check(bool condition, string message)
{
    if (!condition)
        throw new InvalidOperationException(message);
}

try
{
    Console.WriteLine("NX.FS.MANAGED start");
    var drives = DriveInfo.GetDrives();
    var root = Array.Find(drives, d => d.Name == "/");
    Check(root is { IsReady: true }, "SD root missing");
    long bytes = root.TotalSize, free = root.TotalFreeSpace, available = root.AvailableFreeSpace;
    Check(bytes > 0 && free >= 0 && free <= bytes && available >= 0 && available <= bytes, "SD byte counts");
    Check(root.DriveFormat == "sdmc", "SD driver name");
    Console.WriteLine($"NX.FS.MANAGED drives={drives.Length} total={bytes} free={free} available={available}");
    try
    {
        _ = new DriveInfo("/nx-fs-not-mounted/missing").TotalSize;
        throw new InvalidOperationException("Nonexistent drive accepted");
    }
    catch (IOException) { }

    uint mounted = Libnx.Nx.romfsInit();
    Check(mounted == 0, $"romfsInit failed {mounted:X8}");
    try
    {
        var rom = Array.Find(DriveInfo.GetDrives(), drive => drive.Name.TrimEnd('/') == "/romfs");
        Check(rom is { IsReady: true } && rom.DriveFormat == "romfs", "RomFS mount missing");
        Check(File.ReadAllText("/romfs/probe.txt").Trim() == "libnx-storage", "RomFS read");
        try
        {
            _ = rom.TotalFreeSpace;
            throw new InvalidOperationException("Reported a writable RomFS capacity");
        }
        catch (IOException) { }
        Console.WriteLine("NX.FS.MANAGED romfs=mounted contents=ok capacity=rejected");
    }
    finally { Check(Libnx.Nx.romfsExit() == 0, "romfsExit"); }
    Check(!Array.Exists(DriveInfo.GetDrives(), d => d.Name.TrimEnd('/') == "/romfs"), "Remnant mount");

    string timestampPath = Path.GetTempFileName();
    try
    {
        DateTime change = new DateTime(2012, 2, 29, 10, 20, 30, DateTimeKind.Utc);
        try
        {
            File.SetLastWriteTimeUtc(timestampPath, change);
            throw new InvalidOperationException("Timestamp setter reported success");
        }
        catch (IOException error) { Console.WriteLine($"NX.FS.MANAGED timestamp-path={error.GetType().Name}"); }
        using var handle = File.OpenHandle(timestampPath, FileMode.Open, FileAccess.ReadWrite);
        try
        {
            File.SetLastWriteTimeUtc(handle, change);
            throw new InvalidOperationException("Handle timestamp setter reported success");
        }
        catch (IOException error) { Console.WriteLine($"NX.FS.MANAGED timestamp-handle={error.GetType().Name}"); }
    }
    finally { File.Delete(timestampPath); }

    var names = new ConcurrentDictionary<string, int>(StringComparer.OrdinalIgnoreCase);
    var workers = new Task[4];
    for (int i = 0; i != workers.Length; ++i)
    {
        int id = i;
        workers[i] = Task.Run(() =>
        {
            for (int j = 0; j < 8; ++j)
            {
                string file = Path.GetTempFileName();
                Check(names.TryAdd(file, id), "Reused a temp file");
                Check(Path.GetDirectoryName(file) == Path.TrimEndingDirectorySeparator(Path.GetTempPath()), "Wrong temp path");
                Check(file.EndsWith(".tmp", StringComparison.Ordinal) && new FileInfo(file).Length == 0, "Wrong suffix or size");
                File.WriteAllText(file, $"thread {id} round {j}");
                try
                {
                    using var duplicate = new FileStream(file, FileMode.CreateNew);
                    throw new InvalidOperationException("Exclusive create overwrote an existing file");
                }
                catch (IOException) { }
                Check(File.ReadAllText(file) == $"thread {id} round {j}", "Existing contents changed");
                DirectoryInfo directory = Directory.CreateTempSubdirectory("nx-目录-");
                Check(names.TryAdd(directory.FullName, id) && directory.Name.StartsWith("nx-目录-", StringComparison.Ordinal), "Directory prefix");
                string child = Path.Combine(directory.FullName, "child.txt");
                File.Copy(file, child);
                Check(File.ReadAllText(child) == File.ReadAllText(file), "Copy mismatch");
                File.Delete(child);
                if (j == 3) GC.Collect();
            }
        });
    }
    Task.WaitAll(workers);
    Check(names.Count == 64, "Incomplete stress test");
    foreach (string name in names.Keys)
    {
        if (Directory.Exists(name)) Directory.Delete(name);
        else File.Delete(name);
        Check(!Path.Exists(name), "Temp entry survived deletion");
    }
    Console.WriteLine($"NX.FS.MANAGED temps={names.Count} cleanup=ok");
    string source = Path.GetTempFileName();
    try
    {
        byte[] data = new byte[3 * 4096 + 137];
        for (int i = 0; i < data.Length; ++i) data[i] = (byte)(i * 17 + i / 79);
        File.WriteAllBytes(source, data);
        using (var stream = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var mapping = MemoryMappedFile.CreateFromFile(stream, null, 0, MemoryMappedFileAccess.Read,
            HandleInheritability.None, leaveOpen: true))
        {
            stream.Position = 313;
            for (int i = 0; i < 32; ++i)
            {
                int offset = 4096 + 13 * i;
                using var view = mapping.CreateViewAccessor(offset, data.Length - offset, MemoryMappedFileAccess.Read);
                Check(view.ReadByte(0) == data[offset] && view.ReadByte(view.Capacity - 1) == data[^1], "offset view");
                Check(!view.CanWrite && stream.Position == 313, "Read protection or stream position");
                view.Flush();
            }
        }
        using (var mapping = MemoryMappedFile.CreateFromFile(source, FileMode.Open, null, 0, MemoryMappedFileAccess.CopyOnWrite))
        using (var one = mapping.CreateViewAccessor(7, 6001, MemoryMappedFileAccess.CopyOnWrite))
        using (var two = mapping.CreateViewAccessor(7, 6001, MemoryMappedFileAccess.CopyOnWrite))
        {
            one.Write(5000, (byte)(data[5007] ^ 0xff));
            one.Flush();
            Check(two.ReadByte(5000) == data[5007] && one.ReadByte(5000) != data[5007], "Private writes escaped");
        }
        using (var mapping = MemoryMappedFile.CreateFromFile(source, FileMode.Open, null, 0, MemoryMappedFileAccess.ReadWrite))
        {
            try
            {
                using var view = mapping.CreateViewAccessor(0, 512, MemoryMappedFileAccess.ReadWrite);
                throw new InvalidOperationException("Unsupported shared write returned a handle");
            }
            catch (IOException) { }
        }
        Check(File.ReadAllBytes(source).AsSpan().SequenceEqual(data), "View modified its source file");
        Console.WriteLine("NX.FS.MANAGED views=32 private=isolated shared-writes=rejected");
    }
    finally { File.Delete(source); }
    Console.WriteLine("NX.FS.MANAGED PASS exit=0");
    return 0;
}
catch (Exception error)
{
    Console.Error.WriteLine("NX.FS.MANAGED FAIL exit=1 " + error);
    return 1;
}
