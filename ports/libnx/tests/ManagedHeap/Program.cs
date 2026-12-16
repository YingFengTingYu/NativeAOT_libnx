using System;
using System.Runtime.CompilerServices;

// Publish with -p:LibnxGcHeapHardLimitMiB=384 for the negative test.
long available = GC.GetGCMemoryInfo().TotalAvailableMemoryBytes;
Console.WriteLine($"[libnx] managed heap limit {available}");
if (available == 384L * 1024 * 1024)
{
    try { VerifyManagedHeap(); }
    catch (OutOfMemoryException)
    {
        Console.WriteLine("[libnx] expected limit reached");
        return;
    }
    throw new InvalidOperationException("Heap hard limit was not enforced");
}
if (available != 768L * 1024 * 1024)
    throw new InvalidOperationException("Unexpected GC heap hard limit");

// Touch every page, keep more data alive than the default region can hold,
// then collect and repeat to exercise decommit and zero-fill on reuse.
for (int pass = 0; pass < 2; ++pass)
{
    VerifyManagedHeap();
    GC.Collect();
    Console.WriteLine($"[libnx] managed heap pass {pass + 1}");
}

[MethodImpl(MethodImplOptions.NoInlining)]
static void VerifyManagedHeap()
{
    var blocks = new byte[80][];
    for (int n = 0; n < blocks.Length; ++n)
    {
        var block = blocks[n] = new byte[8 * 1024 * 1024];
        for (int i = 0; i < block.Length; i += 4096)
        {
            if (block[i] != 0) throw new InvalidOperationException("Dirty page");
            block[i] = (byte)(n + 1);
        }
    }
    GC.Collect();
    for (int n = 0; n < blocks.Length; ++n)
        for (int i = 0; i < blocks[n].Length; i += 4096)
            if (blocks[n][i] != n + 1) throw new InvalidOperationException("Page lost");
}
