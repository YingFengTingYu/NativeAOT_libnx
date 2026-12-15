using System.Runtime.InteropServices;

namespace Libnx;

// Macros from switch/result.h are not functions in the libnx archive.
public static unsafe partial class Nx
{
    public static bool R_SUCCEEDED(uint result) => result == 0;
    public static bool R_FAILED(uint result) => result != 0;
    public static uint R_MODULE(uint result) => result & 0x1ff;
    public static uint R_DESCRIPTION(uint result) => (result >> 9) & 0x1fff;
    public static uint R_VALUE(uint result) => result & 0x3fffff;
    public static uint MAKERESULT(uint module, uint description) => (module & 0x1ff) | ((description & 0x1fff) << 9);
    public static uint KERNELRESULT(uint description) => MAKERESULT(Module_Kernel, description);

    // Write to newlib stdout (e.g. consoleInit), independently of the .NET debug stream.
    [DllImport("__Internal", ExactSpelling = true)]
    public static extern int puts(byte* text);
}
