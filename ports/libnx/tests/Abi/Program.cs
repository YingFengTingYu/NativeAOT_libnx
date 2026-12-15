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
        CreateProcessFlags flags = new() { is_64bit = 1, address_space = 5, enable_debug = 1 };
        if (Unsafe.As<CreateProcessFlags,uint>(ref flags) != 27)
            throw new Exception("Unexpected bitfield representation");
        Console.WriteLine($"{checks} libnx AArch64 size and offset checks passed");
    }
}
