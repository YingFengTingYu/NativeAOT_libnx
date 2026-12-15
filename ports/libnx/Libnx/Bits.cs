namespace Libnx;

internal static unsafe class Bits
{
    internal static ulong Read(byte* ptr, int offset, int width)
    {
        ulong result = 0;
        for (int i = 0; i < width; i++)
            result |= (ulong)((ptr[(offset + i) >> 3] >> ((offset + i) & 7)) & 1) << i;
        return result;
    }

    internal static void Write(byte* ptr, int offset, int width, ulong value)
    {
        for (int i = 0; i < width; i++)
        {
            int bit = offset + i;
            ref byte b = ref ptr[bit >> 3];
            int mask = 1 << (bit & 7);
            b = (byte)((b & ~mask) | (((value >> i) & 1) != 0 ? mask : 0));
        }
    }
}
