// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// Initial libnx System.Native surface required by the NativeAOT smoke test.
#include <switch.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <limits.h>
#include <time.h>
#include <minipal/time.h>
#include "pal_threading.h"
#include "pal_time.h"
#include "pal_datetime.h"
#include "pal_io.h"
#include "pal_log.h"
#include "pal_random.h"
#include "pal_memory.h"
#include "LibnxPlatform.h"

void SystemNative_Abort(void) { abort(); }
char* SystemNative_GetEnv(const char* name) { return getenv(name); }
// .NET 11 LowLevelLock and LowLevelThreadBlocker use 32-bit futex words.
// A changed value is a successful wake. Only a kernel timeout returns false.
void SystemNative_LowLevelFutex_WaitOnAddress(int32_t* address, int32_t comparand)
{
    svcWaitForAddress(address, ArbitrationType_WaitIfEqual, comparand, -1);
}

int32_t SystemNative_LowLevelFutex_WaitOnAddressTimeout(int32_t* address, int32_t comparand, int32_t timeoutMilliseconds)
{
    Result result = svcWaitForAddress(address, ArbitrationType_WaitIfEqual, comparand,
                                      (int64_t)timeoutMilliseconds * 1000000);
    return result != KERNELRESULT(TimedOut);
}

void SystemNative_LowLevelFutex_WakeByAddressSingle(int32_t* address)
{
    svcSignalToAddress(address, SignalType_Signal, 0, 1);
}

typedef struct ManagedThreadStart
{
    void* (*callback)(void*);
    void* argument;
} ManagedThreadStart;

static uint32_t StartManagedThread(void* value)
{
    ManagedThreadStart start = *(ManagedThreadStart*)value;
    free(value);
    start.callback(start.argument);
    return 0;
}

int32_t SystemNative_CreateThread(uintptr_t stackSize, void* (*startAddress)(void*), void* parameter)
{
    if (!startAddress || stackSize > SIZE_MAX - 0xFFF)
        return false;
    ManagedThreadStart* start = malloc(sizeof(*start));
    if (!start)
        return false;
    start->callback = startAddress;
    start->argument = parameter;
    if (!LibnxStartThread(StartManagedThread, start, stackSize))
    {
        free(start);
        return false;
    }
    return true;
}
int32_t SystemNative_SchedGetCpu(void) { return svcGetCurrentProcessorNumber(); }
int64_t SystemNative_GetTimestamp(void) { return minipal_hires_ticks(); }
int64_t SystemNative_GetLowResolutionTimestamp(void) { return minipal_lowres_ticks(); }
int64_t SystemNative_GetSystemTimeAsTicks(void)
{
    struct timespec time;
    if (clock_gettime(CLOCK_REALTIME, &time) != 0)
        return 0;
    return (int64_t)time.tv_sec * 10000000 + time.tv_nsec / 100;
}
double SystemNative_GetCpuUtilization(ProcessCpuInformation* previous)
{
    // Estimate the pool's CPU load from registered runtime threads, retaining
    // counts after their exit. Unregistered native threads are not included.
    uint64_t busy;
    uint64_t now = armGetSystemTick();
    if (!LibnxGetRuntimeCpuTicks(&busy))
    {
        memset(previous, 0, sizeof(*previous));
        return 0; // Same unavailable-sample fallback as the Unix implementation.
    }
    double utilization = 0;
    if (previous->lastRecordedCurrentTime != 0 && now > previous->lastRecordedCurrentTime &&
        busy >= previous->lastRecordedUserTime)
    {
        utilization = 100.0 * (double)(busy - previous->lastRecordedUserTime) /
                      (double)(now - previous->lastRecordedCurrentTime);
    }
    previous->lastRecordedCurrentTime = now;
    previous->lastRecordedUserTime = busy;
    previous->lastRecordedKernelTime = 0;
    return utilization;
}
void SystemNative_LogError(uint8_t* buffer, int32_t length)
{
    if (buffer && length > 0)
        svcOutputDebugString((char*)buffer, length);
}
void SystemNative_Log(uint8_t* buffer, int32_t length)
{
    SystemNative_LogError(buffer, length);
}
void SystemNative_GetNonCryptographicallySecureRandomBytes(uint8_t* buffer, int32_t length)
{
    if (buffer && length > 0)
        randomGet(buffer, length);
}

static Mutex s_secureRandomLock;
static bool s_secureRandomReady;
int32_t SystemNative_GetCryptographicallySecureRandomBytes(uint8_t* buffer, int32_t length)
{
    if (length < 0 || (length > 0 && !buffer))
    {
        errno = EINVAL;
        return -1;
    }
    if (length == 0)
        return 0;
    mutexLock(&s_secureRandomLock);
    Result result = 0;
    if (!s_secureRandomReady)
    {
        result = csrngInitialize();
        s_secureRandomReady = R_SUCCEEDED(result);
    }
    for (int32_t offset = 0; R_SUCCEEDED(result) && offset < length;)
    {
        size_t count = (size_t)(length - offset);
        if (count > 0x1000)
            count = 0x1000;
        result = csrngGetRandomBytes(buffer + offset, count);
        offset += (int32_t)count;
    }
    mutexUnlock(&s_secureRandomLock);
    if (R_FAILED(result))
    {
        // Never replace a failed secure source with the non-cryptographic RNG.
        memset(buffer, 0, (size_t)length);
        errno = EIO;
        return -1;
    }
    return 0;
}

struct LowLevelMonitor
{
    pthread_mutex_t mutex;
    pthread_cond_t condition;
};
LowLevelMonitor* SystemNative_LowLevelMonitor_Create(void)
{
    LowLevelMonitor* monitor = malloc(sizeof(*monitor));
    if (!monitor)
        return NULL;
    if (pthread_mutex_init(&monitor->mutex, NULL) != 0)
    {
        free(monitor);
        return NULL;
    }
    if (pthread_cond_init(&monitor->condition, NULL) != 0)
    {
        pthread_mutex_destroy(&monitor->mutex);
        free(monitor);
        return NULL;
    }
    return monitor;
}
void SystemNative_LowLevelMonitor_Destroy(LowLevelMonitor* monitor)
{
    if (pthread_cond_destroy(&monitor->condition) != 0 || pthread_mutex_destroy(&monitor->mutex) != 0)
        abort();
    free(monitor);
}
void SystemNative_LowLevelMonitor_Acquire(LowLevelMonitor* monitor)
{
    if (pthread_mutex_lock(&monitor->mutex) != 0)
        abort();
}
void SystemNative_LowLevelMonitor_Release(LowLevelMonitor* monitor)
{
    if (pthread_mutex_unlock(&monitor->mutex) != 0)
        abort();
}
void SystemNative_LowLevelMonitor_Wait(LowLevelMonitor* monitor)
{
    if (pthread_cond_wait(&monitor->condition, &monitor->mutex) != 0)
        abort();
}
int32_t SystemNative_LowLevelMonitor_TimedWait(LowLevelMonitor* monitor, int32_t milliseconds)
{
    if (milliseconds < 0)
        abort();
    struct timespec deadline;
    if (clock_gettime(CLOCK_REALTIME, &deadline) != 0)
        abort();
    uint64_t nanoseconds = (uint64_t)deadline.tv_nsec + (uint64_t)milliseconds * 1000000;
    deadline.tv_sec += nanoseconds / 1000000000;
    deadline.tv_nsec = nanoseconds % 1000000000;
    int result = pthread_cond_timedwait(&monitor->condition, &monitor->mutex, &deadline);
    if (result != 0 && result != ETIMEDOUT)
        abort();
    return result == 0;
}
void SystemNative_LowLevelMonitor_Signal_Release(LowLevelMonitor* monitor)
{
    if (pthread_cond_signal(&monitor->condition) != 0 || pthread_mutex_unlock(&monitor->mutex) != 0)
        abort();
}

typedef struct AnonymousMapping
{
    uintptr_t address;
    size_t size;
    struct AnonymousMapping* next;
} AnonymousMapping;
static Mutex s_mappingLock;
static AnonymousMapping* s_mappings;

void* SystemNative_MMap(void* hint, uint64_t length, int32_t protection, int32_t flags, intptr_t fd, int64_t offset)
{
    (void)hint;
    if (length == 0 || length > SIZE_MAX - 0xFFF || flags != (PAL_MAP_PRIVATE | PAL_MAP_ANONYMOUS) ||
        fd != -1 || offset != 0 || (protection != PAL_PROT_NONE && protection != PAL_PROT_READ &&
        protection != (PAL_PROT_READ | PAL_PROT_WRITE)))
    {
        errno = ENOTSUP;
        return (void*)-1;
    }
    size_t size = (length + 0xFFF) & ~(size_t)0xFFF;
    AnonymousMapping* entry = malloc(sizeof(*entry));
    void* memory = aligned_alloc(0x1000, size);
    if (!entry || !memory)
    {
        free(entry);
        free(memory);
        errno = ENOMEM;
        return (void*)-1;
    }
    memset(memory, 0, size);
    if (protection != (PAL_PROT_READ | PAL_PROT_WRITE) &&
        R_FAILED(svcSetMemoryPermission(memory, size, protection)))
    {
        free(memory);
        free(entry);
        errno = ENOTSUP;
        return (void*)-1;
    }
    entry->address = (uintptr_t)memory;
    entry->size = size;
    mutexLock(&s_mappingLock);
    entry->next = s_mappings;
    s_mappings = entry;
    mutexUnlock(&s_mappingLock);
    return memory;
}

int32_t SystemNative_MUnmap(void* address, uint64_t length)
{
    if (length == 0 || length > SIZE_MAX - 0xFFF)
    {
        errno = EINVAL;
        return -1;
    }
    size_t size = (length + 0xFFF) & ~(size_t)0xFFF;
    mutexLock(&s_mappingLock);
    AnonymousMapping** current = &s_mappings;
    while (*current && ((*current)->address != (uintptr_t)address || (*current)->size != size))
        current = &(*current)->next;
    if (!*current || R_FAILED(svcSetMemoryPermission(address, size, Perm_Rw)))
    {
        mutexUnlock(&s_mappingLock);
        errno = EINVAL;
        return -1;
    }
    AnonymousMapping* entry = *current;
    *current = entry->next;
    mutexUnlock(&s_mappingLock);
    free(address);
    free(entry);
    return 0;
}

int32_t SystemNative_MProtect(void* address, uint64_t length, int32_t protection)
{
    uintptr_t start = (uintptr_t)address;
    if (length == 0 || (start & 0xFFF) != 0 || length > SIZE_MAX - 0xFFF ||
        (protection != PAL_PROT_NONE && protection != PAL_PROT_READ && protection != (PAL_PROT_READ | PAL_PROT_WRITE)))
    {
        errno = EINVAL;
        return -1;
    }
    size_t size = (length + 0xFFF) & ~(size_t)0xFFF;
    mutexLock(&s_mappingLock);
    bool found = false;
    for (AnonymousMapping* entry = s_mappings; entry; entry = entry->next)
    {
        if (start >= entry->address && size <= entry->size && start - entry->address <= entry->size - size)
        {
            found = true;
            break;
        }
    }
    Result result = found ? svcSetMemoryPermission(address, size, protection) : 1;
    mutexUnlock(&s_mappingLock);
    if (result != 0)
    {
        errno = EINVAL;
        return -1;
    }
    return 0;
}
