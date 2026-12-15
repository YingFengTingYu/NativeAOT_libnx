using System;

namespace Libnx;

// Callable counterparts of libnx macros. C initializers become value types,
// variadic input becomes spans and dispatch payloads stay pinned for the call.
public static unsafe partial class Nx
{
    public static uint BIT(int n) => 1u << n;
    public static ulong BITL(int n) => 1ul << n;
    public static uint RGBA8(uint r, uint g, uint b, uint a) =>
        (r & 255) | ((g & 255) << 8) | ((b & 255) << 16) | (a << 24);
    public static uint RGBA8_MAXALPHA(uint r, uint g, uint b) => RGBA8(r, g, b, 255);
    public static uint RGBX8(uint r, uint g, uint b) => RGBA8(r, g, b, 0);
    public static uint BGRA8(uint r, uint g, uint b, uint a) => RGBA8(b, g, r, a);
    public static uint BGRA8_MAXALPHA(uint r, uint g, uint b) => BGRA8(r, g, b, 255);
    public static ushort RGB565(uint r, uint g, uint b) =>
        (ushort)(((r & 31) << 11) | ((g & 63) << 5) | (b & 31));
    public static ushort RGB565_FROM_RGB8(uint r, uint g, uint b) => RGB565(r >> 3, g >> 2, b >> 3);
    public static ushort RGBA4(uint r, uint g, uint b, uint a) =>
        (ushort)((r & 15) | ((g & 15) << 4) | ((b & 15) << 8) | ((a & 15) << 12));
    public static ushort RGBA4_MAXALPHA(uint r, uint g, uint b) => RGBA4(r, g, b, 15);
    public static ushort RGBA4_FROM_RGBA8(uint r, uint g, uint b, uint a) => RGBA4(r >> 4, g >> 4, b >> 4, a >> 4);
    public static ushort RGBA4_FROM_RGBA8_MAXALPHA(uint r, uint g, uint b) => RGBA4_MAXALPHA(r >> 4, g >> 4, b >> 4);
    public static uint MAKEHOSVERSION(uint major, uint minor, uint micro) => (major << 16) | (minor << 8) | micro;
    public static uint APPEARANCE_CATEGORY(uint x) => (x & 0xffc0) >> 6;
    public static uint AUDREN_NODEID(uint a, uint b, uint c) => (a << 28) | ((b & 0xfff) << 16) | (c & 0xffff);
    public static uint NV_EVENT_ID_CTRL__SYNCPT(uint slot, uint syncpt) => (1u << 28) | (syncpt << 16) | slot;
    public static string CONSOLE_ESC(string code) => "\u001b[" + code;
    public static void padInitialize(PadState* pad, params ReadOnlySpan<uint> ids)
    {
        ulong mask = 0;
        foreach (uint id in ids) mask |= BITL(checked((int)id));
        padInitializeWithMask(pad, mask);
    }
    public static uint waitMulti(int* index, ulong timeout, params ReadOnlySpan<Waiter> objects)
    {
        fixed (Waiter* p = objects) return waitObjects(index, p, objects.Length, timeout);
    }
    public static uint waitMultiHandle(int* index, ulong timeout, params ReadOnlySpan<uint> handles)
    {
        fixed (uint* p = handles) return waitHandles(index, p, handles.Length, timeout);
    }
    public static HipcRequest hipcMakeRequestInline(void* data, HipcMetadata meta = default) => hipcMakeRequest(data, meta);
    public static void serviceAssumeDomain(Service* service)
    {
        if (service == null || service->object_id == 0) throw new ArgumentException("A domain object is required.");
    }

    public static uint serviceDispatch(Service* service, uint id, SfDispatchParams options = default) =>
        serviceDispatchImpl(service, id, null, 0, null, 0, options);

    public static uint serviceDispatchIn<T>(Service* service, uint id, in T input, SfDispatchParams options = default)
        where T : unmanaged
    {
        fixed (T* p = &input)
            return serviceDispatchImpl(service, id, p, (uint)sizeof(T), null, 0, options);
    }

    public static uint serviceDispatchOut<T>(Service* service, uint id, out T output, SfDispatchParams options = default)
        where T : unmanaged
    {
        output = default;
        fixed (T* p = &output)
            return serviceDispatchImpl(service, id, null, 0, p, (uint)sizeof(T), options);
    }

    public static uint serviceDispatchInOut<T, U>(Service* service, uint id, in T input, out U output, SfDispatchParams options = default)
        where T : unmanaged where U : unmanaged
    {
        output = default;
        fixed (T* p = &input)
        fixed (U* q = &output)
            return serviceDispatchImpl(service, id, p, (uint)sizeof(T), q, (uint)sizeof(U), options);
    }

    public static uint tipcDispatch(TipcService* service, uint id, TipcDispatchParams options = default) =>
        tipcDispatchImpl(service, id, null, 0, null, 0, options);

    public static uint tipcDispatchIn<T>(TipcService* service, uint id, in T input, TipcDispatchParams options = default)
        where T : unmanaged
    {
        fixed (T* p = &input)
            return tipcDispatchImpl(service, id, p, (uint)sizeof(T), null, 0, options);
    }

    public static uint tipcDispatchOut<T>(TipcService* service, uint id, out T output, TipcDispatchParams options = default)
        where T : unmanaged
    {
        output = default;
        fixed (T* p = &output)
            return tipcDispatchImpl(service, id, null, 0, p, (uint)sizeof(T), options);
    }

    public static uint tipcDispatchInOut<T, U>(TipcService* service, uint id, in T input, out U output, TipcDispatchParams options = default)
        where T : unmanaged where U : unmanaged
    {
        output = default;
        fixed (T* p = &input)
        fixed (U* q = &output)
            return tipcDispatchImpl(service, id, p, (uint)sizeof(T), q, (uint)sizeof(U), options);
    }
}
