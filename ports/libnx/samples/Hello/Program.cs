using System;
using Libnx;
using static Libnx.Nx;

unsafe
{
    ReadOnlySpan<byte> message = "Hello from C# on net11.0-libnx! Press + to exit.\n\0"u8;
    fixed (byte* p = message)
    {
        svcOutputDebugString(p, (ulong)message.Length - 1);
        consoleInit(null);
        puts(p);
        consoleUpdate(null);
    }
    Console.WriteLine("Hello from C# on net11.0-libnx! Press + to exit.");
    padConfigureInput(1, HidNpadStyleSet_NpadStandard);
    PadState pad = default;
    padInitializeDefault(&pad);
    GC.Collect();
    while (appletMainLoop() != 0)
    {
        padUpdate(&pad);
        if ((padGetButtonsDown(&pad) & HidNpadButton_Plus) != 0)
            break;
        consoleUpdate(null);
    }
    consoleExit(null);
}
