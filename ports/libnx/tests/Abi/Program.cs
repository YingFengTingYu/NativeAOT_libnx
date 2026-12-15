using System;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Libnx;

partial class Program
{
    static int checks;
    static void Check<T>(int size) where T : unmanaged
    {
        if (Unsafe.SizeOf<T>() != size)
            throw new Exception($"{typeof(T)} has size {Unsafe.SizeOf<T>()}, expected {size}");
        checks++;
    }
    static void Offset<T>(string field, int offset) where T : unmanaged
    {
        int got = Marshal.OffsetOf<T>(field).ToInt32();
        if (got != offset)
            throw new Exception($"{typeof(T)}.{field} has offset {got}, expected {offset}");
        checks++;
    }
    static void Main()
    {
        Verify();
        if (Nx.RGBA8(1, 2, 3, 255) != 0xff030201 || Nx.RGB565_FROM_RGB8(255, 0, 0) != 0xf800 ||
            Nx.CONSOLE_RED != Nx.CONSOLE_ESC("31;1m") || Nx.BITL(32) != 0x100000000ul ||
            Nx.R_DESCRIPTION(Nx.KERNELRESULT(101)) != 101 || Nx.PAD_ANY_ID_MASK != 0x1000100fful)
            throw new Exception("Unexpected result from libnx macro helpers");
        CreateProcessFlags flags = new() { is_64bit = 1, address_space = 5, enable_debug = 1 };
        if (Unsafe.As<CreateProcessFlags,uint>(ref flags) != 27)
            throw new Exception("Unexpected bitfield representation");
        Console.WriteLine($"{checks} libnx AArch64 size and offset checks passed");
    }
}
