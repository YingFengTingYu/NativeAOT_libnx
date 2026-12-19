// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
#include <switch.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <sys/stat.h>
#include <limits.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <time.h>
#include "pal_io.h"
#include "pal_mount.h"
#include "pal_random.h"
#include "pal_time.h"
#include "pal_process.h"
#include "pal_uid.h"
#include "LibnxPlatform.h"
#include "pal_libnx_networking.h"

c_static_assert(sizeof(off_t) == sizeof(int64_t));
c_static_assert(S_IFREG == PAL_S_IFREG && S_IFDIR == PAL_S_IFDIR && S_IFMT == PAL_S_IFMT);
c_static_assert(SEEK_SET == PAL_SEEK_SET && SEEK_CUR == PAL_SEEK_CUR && SEEK_END == PAL_SEEK_END);

// Newlib has no pread/pwrite implementation in this toolchain. Serialize all
// position-changing System.Native operations around seek/read-or-write/restore.
// Sharing these descriptors with concurrent native stdio is not supported yet.
static Mutex s_positionLock;
void LibnxInitializeDebugStdio(void);

static bool IsRomFsPath(const char* path)
{
    return strncmp(path, "/romfs", 6) == 0 && (path[6] == '/' || path[6] == '\0');
}

// SD remains the managed Unix root; /romfs is reserved for the host-mounted
// read-only RomFS. Managed paths must be Unix-rooted before BCL normalization.
// Relative paths follow libnx's working directory.
static const char* NativePath(const char* path, char buffer[FS_MAX_PATH + 8])
{
    if (!path)
    {
        errno = EINVAL;
        return NULL;
    }
    if (path[0] != '/')
        return path;
    size_t length = strlen(path);
    if (length >= FS_MAX_PATH)
    {
        errno = ENAMETOOLONG;
        return NULL;
    }
    if (IsRomFsPath(path))
    {
        memcpy(buffer, "romfs:", 6);
        if (path[6] == '\0')
            memcpy(buffer + 6, "/", 2);
        else
            memcpy(buffer + 6, path + 6, length - 5);
        return buffer;
    }
    memcpy(buffer, "sdmc:", 5);
    memcpy(buffer + 5, path, length + 1);
    return buffer;
}

static bool ValidDescriptor(intptr_t fd)
{
    if (fd < 0 || fd > INT_MAX)
    {
        errno = EBADF;
        return false;
    }
    return true;
}

int32_t SystemNative_ChDir(const char* path)
{
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    return native ? chdir(native) : -1;
}

int32_t SystemNative_Rename(const char* oldPath, const char* newPath)
{
    char oldBuffer[FS_MAX_PATH + 8], newBuffer[FS_MAX_PATH + 8];
    const char* nativeOld = NativePath(oldPath, oldBuffer);
    const char* nativeNew = NativePath(newPath, newBuffer);
    return nativeOld && nativeNew ? rename(nativeOld, nativeNew) : -1;
}

static void ConvertStatus(const struct stat* source, FileStatus* output)
{
    memset(output, 0, sizeof(*output));
    output->Mode = source->st_mode;
    output->Uid = source->st_uid;
    output->Gid = source->st_gid;
    output->Size = source->st_size;
    output->ATime = source->st_atime;
    output->MTime = source->st_mtime;
    output->CTime = source->st_ctime;
    output->Dev = source->st_dev;
    output->RDev = source->st_rdev;
    output->Ino = source->st_ino;
}

int32_t SystemNative_FStat(intptr_t fd, FileStatus* output)
{
    if (!ValidDescriptor(fd))
        return -1;
    struct stat status;
    int result = fstat((int)fd, &status);
    if (result == 0)
        ConvertStatus(&status, output);
    return result;
}

int32_t SystemNative_Stat(const char* path, FileStatus* output)
{
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    if (!native)
        return -1;
    struct stat status;
    int result = stat(native, &status);
    if (result == 0)
        ConvertStatus(&status, output);
    return result;
}

int32_t SystemNative_LStat(const char* path, FileStatus* output)
{
    // libnx fsdev filesystems do not provide symbolic links.
    return SystemNative_Stat(path, output);
}

intptr_t SystemNative_Open(const char* path, int32_t flags, int32_t mode)
{
    int nativeFlags;
    switch (flags & PAL_O_ACCESS_MODE_MASK)
    {
        case PAL_O_RDONLY: nativeFlags = O_RDONLY; break;
        case PAL_O_WRONLY: nativeFlags = O_WRONLY; break;
        case PAL_O_RDWR: nativeFlags = O_RDWR; break;
        default: errno = EINVAL; return -1;
    }
    const int knownFlags = PAL_O_ACCESS_MODE_MASK | PAL_O_CLOEXEC | PAL_O_CREAT | PAL_O_EXCL |
                           PAL_O_TRUNC | PAL_O_SYNC | PAL_O_NOFOLLOW;
    if (flags & ~knownFlags)
    {
        errno = EINVAL;
        return -1;
    }
    if (flags & PAL_O_CLOEXEC) nativeFlags |= O_CLOEXEC;
    if (flags & PAL_O_CREAT) nativeFlags |= O_CREAT;
    if (flags & PAL_O_EXCL) nativeFlags |= O_EXCL;
    if (flags & PAL_O_TRUNC) nativeFlags |= O_TRUNC;
    if (flags & PAL_O_SYNC) nativeFlags |= O_SYNC;
    if (flags & PAL_O_NOFOLLOW) nativeFlags |= O_NOFOLLOW;
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    return native ? open(native, nativeFlags, mode) : -1;
}

int32_t SystemNative_Close(intptr_t fd)
{
    if (!ValidDescriptor(fd)) return -1;
    mutexLock(&s_positionLock);
    int result = LibnxCloseDescriptor((int)fd);
    mutexUnlock(&s_positionLock);
    return result;
}
int32_t SystemNative_FSync(intptr_t fd) { return ValidDescriptor(fd) ? fsync((int)fd) : -1; }
int32_t SystemNative_FTruncate(intptr_t fd, int64_t length)
{
    if (length < 0) { errno = EINVAL; return -1; }
    if (!ValidDescriptor(fd)) return -1;
    mutexLock(&s_positionLock);
    int result = ftruncate((int)fd, length);
    mutexUnlock(&s_positionLock);
    return result;
}
int64_t SystemNative_LSeek(intptr_t fd, int64_t offset, int32_t whence)
{
    if (whence != PAL_SEEK_SET && whence != PAL_SEEK_CUR && whence != PAL_SEEK_END)
    {
        errno = EINVAL;
        return -1;
    }
    if (!ValidDescriptor(fd)) return -1;
    mutexLock(&s_positionLock);
    int64_t result = lseek((int)fd, offset, whence);
    mutexUnlock(&s_positionLock);
    return result;
}
int32_t SystemNative_Read(intptr_t fd, void* buffer, int32_t size)
{
    if (size < 0) { errno = EINVAL; return -1; }
    if (!ValidDescriptor(fd)) return -1;
    mutexLock(&s_positionLock);
    int32_t result = read((int)fd, buffer, (size_t)size);
    mutexUnlock(&s_positionLock);
    return result;
}
int32_t SystemNative_Write(intptr_t fd, const void* buffer, int32_t size)
{
    if (size < 0) { errno = EINVAL; return -1; }
    if (!ValidDescriptor(fd)) return -1;
    if (fd == 1 || fd == 2)
        LibnxInitializeDebugStdio();
    mutexLock(&s_positionLock);
    int32_t result = write((int)fd, buffer, (size_t)size);
    mutexUnlock(&s_positionLock);
    return result;
}

static int64_t PositionedIoLocked(intptr_t fd, void* buffer, size_t size, int64_t offset, bool writing)
{
    int64_t result = -1;
    off_t saved = lseek((int)fd, 0, SEEK_CUR);
    if (saved >= 0 && lseek((int)fd, offset, SEEK_SET) >= 0)
    {
        result = writing ? write((int)fd, buffer, (size_t)size) : read((int)fd, buffer, (size_t)size);
        int operationError = errno;
        if (lseek((int)fd, saved, SEEK_SET) < 0 && result >= 0)
            result = -1;
        else
            errno = operationError;
    }
    return result;
}
static int32_t PositionedIo(intptr_t fd, void* buffer, int32_t size, int64_t offset, bool writing)
{
    if (size < 0 || offset < 0) { errno = EINVAL; return -1; }
    if (!ValidDescriptor(fd)) return -1;
    mutexLock(&s_positionLock);
    int32_t result = PositionedIoLocked(fd, buffer, (size_t)size, offset, writing);
    mutexUnlock(&s_positionLock);
    return result;
}
int32_t SystemNative_PRead(intptr_t fd, void* buffer, int32_t size, int64_t offset)
{
    return PositionedIo(fd, buffer, size, offset, false);
}
int32_t SystemNative_PWrite(intptr_t fd, void* buffer, int32_t size, int64_t offset)
{
    return PositionedIo(fd, buffer, size, offset, true);
}

static int64_t VectorIo(intptr_t fd, IOVector* vectors, int32_t count, int64_t offset, bool writing, bool positioned)
{
    if (count < 0 || count > 1024 || offset < 0 || (count > 0 && !vectors))
    {
        errno = EINVAL;
        return -1;
    }
    if (!ValidDescriptor(fd)) return -1;
    uint64_t requested = 0;
    for (int32_t index = 0; index < count; index++)
    {
        if (vectors[index].Count > (uint64_t)INT64_MAX - (uint64_t)offset - requested)
        {
            errno = EOVERFLOW;
            return -1;
        }
        requested += vectors[index].Count;
    }
    mutexLock(&s_positionLock);
    int64_t total = 0;
    if (positioned && count == 0 && lseek((int)fd, 0, SEEK_CUR) < 0)
        total = -1;
    for (int32_t index = 0; index < count; index++)
    {
        int64_t completed;
        if (positioned)
            completed = PositionedIoLocked(fd, vectors[index].Base, vectors[index].Count, offset + total, writing);
        else if (writing)
            completed = write((int)fd, vectors[index].Base, vectors[index].Count);
        else
            completed = read((int)fd, vectors[index].Base, vectors[index].Count);
        if (completed < 0)
        {
            if (total == 0)
                total = -1;
            break;
        }
        total += completed;
        if ((uint64_t)completed < vectors[index].Count)
            break;
    }
    mutexUnlock(&s_positionLock);
    return total;
}
int64_t SystemNative_PReadV(intptr_t fd, IOVector* vectors, int32_t count, int64_t offset)
{
    return VectorIo(fd, vectors, count, offset, false, true);
}
int64_t SystemNative_PWriteV(intptr_t fd, IOVector* vectors, int32_t count, int64_t offset)
{
    return VectorIo(fd, vectors, count, offset, true, true);
}
int64_t SystemNative_ReadV(intptr_t fd, IOVector* vectors, int32_t count)
{
    return VectorIo(fd, vectors, count, 0, false, false);
}
int64_t SystemNative_WriteV(intptr_t fd, IOVector* vectors, int32_t count)
{
    if (fd == 1 || fd == 2) LibnxInitializeDebugStdio();
    return VectorIo(fd, vectors, count, 0, true, false);
}

// The Switch newlib mkdtemp returns ENOSYS. Create exclusively on the device,
// including when multiple managed callers use the same prefix concurrently.
// Keep the caller's Unix path (never copy an sdmc: prefix into a .NET string).
static int CreateTemp(char* path, int32_t suffixLength, bool directory)
{
    if (path == NULL || suffixLength < 0) { errno = EINVAL; return -1; }
    size_t length = strlen(path);
    if (length < (size_t)suffixLength + 6) { errno = EINVAL; return -1; }
    char* tag = path + length - suffixLength - 6;
    if (memcmp(tag, "XXXXXX", 6) != 0) { errno = EINVAL; return -1; }

    char buffer[FS_MAX_PATH + 8];
    bool createDefaultRoot = strncmp(path, "/tmp/", 5) == 0;
    // The filesystem can be case-insensitive. Use 30 bits without case aliases.
    static const char alphabet[] = "abcdefghijklmnopqrstuvwxyz234567";
    for (int attempt = 0; attempt != 128; ++attempt)
    {
        uint32_t bits;
        if (SystemNative_GetCryptographicallySecureRandomBytes((uint8_t*)&bits, sizeof(bits)) != 0)
            return -1;
        for (int i = 0; i < 6; ++i, bits >>= 5)
            tag[i] = alphabet[bits & 31];
        const char* native = NativePath(path, buffer);
        if (!native) return -1;
        int result = directory ? mkdir(native, 0700) : open(native, O_RDWR | O_CREAT | O_EXCL, 0600);
        if (result < 0 && errno == ENOENT && createDefaultRoot)
        {
            // A fresh SD has no /tmp. Never create a caller-specified TMPDIR.
            createDefaultRoot = false;
            if (mkdir("sdmc:/tmp", 0700) == 0 || errno == EEXIST) continue;
            return -1;
        }
        if (result >= 0 || errno != EEXIST) return result;
    }
    errno = EEXIST;
    return -1;
}

char* SystemNative_MkdTemp(char* path)
{
    return CreateTemp(path, 0, true) == 0 ? path : NULL;
}

intptr_t SystemNative_MksTemps(char* path, int32_t suffixLength)
{
    return CreateTemp(path, suffixLength, false);
}

int32_t SystemNative_GetAllMountPoints(MountPointFound onFound, void* context)
{
    if (onFound == NULL) { errno = EINVAL; return -1; }
    if (fsdevGetDeviceFileSystem("sdmc") != NULL) onFound(context, "/");
    // Do not mount a RomFS just to enumerate drives.
    struct stat info;
    if (stat("romfs:/", &info) == 0 && S_ISDIR(info.st_mode)) onFound(context, "/romfs");
    return 0;
}

int32_t SystemNative_GetSpaceInfoForMountPoint(const char* name, MountPointInformation* output)
{
    if (name == NULL || output == NULL) { errno = EINVAL; return -1; }
    memset(output, 0, sizeof(*output));
    FileStatus info;
    if (SystemNative_Stat(name, &info) != 0) return -1;
    if (IsRomFsPath(name)) { errno = ENOTSUP; return -1; }
    if (name[0] != '/') { errno = EINVAL; return -1; }
    FsFileSystem* sd = fsdevGetDeviceFileSystem("sdmc");
    if (!sd) { errno = ENODEV; return -1; }
    s64 total = -1, freeBytes = -1;
    if (R_FAILED(fsFsGetTotalSpace(sd, "/", &total)) || R_FAILED(fsFsGetFreeSpace(sd, "/", &freeBytes)) ||
        total <= 0 || freeBytes < 0 || freeBytes > total)
    {
        errno = EIO;
        return -1;
    }
    output->TotalSize = (uint64_t)total;
    output->AvailableFreeSpace = output->TotalFreeSpace = (uint64_t)freeBytes;
    return 0;
}

// The managed Unix implementation first calls RealPath before looking up a
// drive's format. Neither fsdev nor romfs supports symbolic links.
char* SystemNative_RealPath(const char* path)
{
    FileStatus info;
    if (SystemNative_Stat(path, &info) != 0) return NULL;
    char result[FS_MAX_PATH + 8];
    if (*path == '/')
        strcpy(result, "/");
    else if (!SystemNative_GetCwd(result, sizeof(result)))
        return NULL;
    size_t used = strlen(result);
    while (used > 1 && result[used - 1] == '/') --used;
    while (*path)
    {
        if (*path == '/') { ++path; continue; }
        size_t length = strcspn(path, "/");
        if (length == 2 && path[0] == '.' && path[1] == '.')
        {
            while (used > 1 && result[used - 1] != '/') --used;
            if (used > 1) --used;
        }
        else if (length != 1 || path[0] != '.')
        {
            if (used + length + 2 > sizeof(result)) { errno = ENAMETOOLONG; return NULL; }
            if (used > 1) result[used++] = '/';
            memcpy(result + used, path, length);
            used += length;
        }
        path += length;
    }
    result[used] = '\0';
    return strdup(result);
}

int32_t SystemNative_GetFileSystemTypeNameForMountPoint(const char* name, char* buffer, int32_t length, int64_t* type)
{
    if (!name || !buffer || !type || length <= 0 || *name != '/') { errno = EINVAL; return -1; }
    FileStatus info;
    if (SystemNative_Stat(name, &info) != 0) return -1;
    // This is the mounted libnx driver. The physical SD format is not exposed.
    const char* format = IsRomFsPath(name) ? "romfs" : "sdmc";
    if (strlen(format) >= (size_t)length) { errno = ERANGE; return -1; }
    strcpy(buffer, format);
    *type = -1;
    return 0;
}

int32_t SystemNative_MkDir(const char* path, int32_t mode)
{
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    return native ? mkdir(native, mode) : -1;
}
int32_t SystemNative_RmDir(const char* path)
{
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    return native ? rmdir(native) : -1;
}
int32_t SystemNative_Unlink(const char* path)
{
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    return native ? unlink(native) : -1;
}
DIR* SystemNative_OpenDir(const char* path)
{
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    return native ? opendir(native) : NULL;
}
int32_t SystemNative_CloseDir(DIR* directory) { return closedir(directory); }
int32_t SystemNative_ReadDir(DIR* directory, DirectoryEntry* output)
{
    errno = 0;
    struct dirent* entry = readdir(directory);
    memset(output, 0, sizeof(*output));
    if (!entry)
        return errno ? errno : -1;
    output->Name = entry->d_name;
    output->NameLength = strlen(entry->d_name);
    output->InodeType = PAL_DT_UNKNOWN;
    return 0;
}
char* SystemNative_GetCwd(char* buffer, int32_t size)
{
    if (!buffer || size <= 0) { errno = EINVAL; return NULL; }
    char native[FS_MAX_PATH + 8];
    if (!getcwd(native, sizeof(native)))
        return NULL;
    const char* path = native;
    if (strncmp(path, "sdmc:", 5) == 0)
        path += 5;
    else if (strncmp(path, "romfs:/", 7) == 0)
    {
        // Replacing "romfs:" with "/romfs" preserves the path length.
        memcpy(native, "/romfs", 6);
    }
    if (path[0] != '/') { errno = ENOTSUP; return NULL; }
    size_t length = strlen(path);
    if (length >= (size_t)size) { errno = ERANGE; return NULL; }
    memcpy(buffer, path, length + 1);
    return buffer;
}

// Optional filesystem capabilities: report absence so managed callers can use
// their supported fallback paths, without claiming that locking succeeded.
// Neither fsdev nor romfsdev implements advisory file locks.
uint32_t SystemNative_FileSystemSupportsLocking(intptr_t fd, int32_t lockOperation, int32_t accessWrite)
{
    (void)fd;
    (void)lockOperation;
    (void)accessWrite;
    return 0;
}

int64_t SystemNative_SysConf(int32_t name)
{
    if (name == PAL_SC_PAGESIZE) return 0x1000;
    if (name == PAL_SC_CLK_TCK) return CLOCKS_PER_SEC;
    errno = EINVAL;
    return -1;
}

int32_t SystemNative_GetPid(void) { return (int32_t)LibnxProcessId(); }

int32_t SystemNative_FLock(intptr_t fd, int32_t operation) { (void)fd; (void)operation; errno = ENOTSUP; return -1; }
int32_t SystemNative_FAllocate(intptr_t fd, int64_t offset, int64_t length)
{ (void)fd; (void)offset; (void)length; errno = ENOTSUP; return -1; }
int32_t SystemNative_PosixFAdvise(intptr_t fd, int64_t offset, int64_t length, int32_t advice)
{ (void)fd; (void)offset; (void)length; (void)advice; return ENOTSUP; }
uint32_t SystemNative_GetFileSystemType(intptr_t fd) { (void)fd; return 0; }
int32_t SystemNative_LChflagsCanSetHiddenFlag(void) { return 0; }
int32_t SystemNative_CanGetHiddenFlag(void) { return 0; }

// fsdev exposes a single synthetic Unix owner for its filesystem entries.
uint32_t SystemNative_GetEUid(void) { return 0; }
uint32_t SystemNative_GetEGid(void) { return 0; }
int32_t SystemNative_GetGroups(int32_t count, uint32_t* groups)
{
    if (count < 0 || (count > 0 && !groups)) { errno = EINVAL; return -1; }
    if (count > 0)
        groups[0] = 0;
    return 1;
}

int32_t SystemNative_ReadLink(const char* path, char* output, int32_t size)
{
    (void)output;
    if (size < 0) { errno = EINVAL; return -1; }
    char buffer[FS_MAX_PATH + 8];
    const char* native = NativePath(path, buffer);
    if (!native)
        return -1;
    struct stat status;
    if (stat(native, &status) != 0)
        return -1;
    errno = EINVAL; // fsdev entries are not symbolic links.
    return -1;
}
int32_t SystemNative_GetPwUidR(uint32_t uid, Passwd* result, char* buffer, int32_t size)
{
    (void)uid; (void)buffer;
    if (!result || size < 0) return EINVAL;
    memset(result, 0, sizeof(*result));
    return -1; // This filesystem host has no passwd database.
}

// The Switch process cannot exec a child, create Unix shared-memory objects
// or persist anonymous pages to a file. Report that to BCL capability probes.
static int UnsupportedFileOperation(void) { errno = ENOTSUP; return -1; }
// Horizon exposes read-only FsTimeStampRaw metadata, no utimens operation.
// Preserve the failure contract on both paths instead of a missing P/Invoke.
int32_t SystemNative_UTimensat(const char* path, TimeSpec* times)
{
    (void)times;
    FileStatus status;
    return SystemNative_Stat(path, &status) == 0 ? UnsupportedFileOperation() : -1;
}
int32_t SystemNative_FUTimens(intptr_t fd, TimeSpec* times)
{
    (void)times;
    FileStatus status;
    return SystemNative_FStat(fd, &status) == 0 ? UnsupportedFileOperation() : -1;
}
int32_t SystemNative_IsMemfdSupported(void) { return 0; }
intptr_t SystemNative_MemfdCreate(const char* name, int32_t readOnly)
{ (void)name; (void)readOnly; return UnsupportedFileOperation(); }
intptr_t SystemNative_ShmOpen(const char* name, int32_t flags, int32_t mode)
{ (void)name; (void)flags; (void)mode; return UnsupportedFileOperation(); }
int32_t SystemNative_ShmUnlink(const char* name)
{ (void)name; return UnsupportedFileOperation(); }
int32_t SystemNative_MAdvise(void* address, uint64_t length, int32_t advice)
{ (void)address; (void)length; (void)advice; return UnsupportedFileOperation(); }
int32_t SystemNative_MSync(void* address, uint64_t length, int32_t flags)
{ (void)address; (void)length; (void)flags; return UnsupportedFileOperation(); }
int32_t SystemNative_ChMod(const char* path, int32_t mode)
{ (void)path; (void)mode; return UnsupportedFileOperation(); }
int32_t SystemNative_FChMod(intptr_t fd, int32_t mode)
{ (void)fd; (void)mode; return UnsupportedFileOperation(); }
int32_t SystemNative_Link(const char* source, const char* target)
{ (void)source; (void)target; return UnsupportedFileOperation(); }

int32_t SystemNative_FcntlGetFD(intptr_t fd)
{
    return ValidDescriptor(fd) ? fcntl((int)fd, F_GETFD) : -1;
}
int32_t SystemNative_FcntlSetFD(intptr_t fd, int32_t flags)
{
    if (!ValidDescriptor(fd)) return -1;
    return fcntl((int)fd, F_SETFD, (flags & PAL_O_CLOEXEC) ? FD_CLOEXEC : 0);
}

static int WaitForIo(intptr_t fd, short events)
{
    struct pollfd pfd = { .fd = (int)fd, .events = events };
    int result;
    do { result = poll(&pfd, 1, -1); } while (result < 0 && errno == EINTR);
    return result;
}
int32_t SystemNative_ReadFromNonblocking(intptr_t fd, void* buffer, int32_t size)
{
    int32_t result;
    do {
        result = SystemNative_Read(fd, buffer, size);
    } while (result < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) && WaitForIo(fd, POLLIN) > 0);
    return result;
}
int32_t SystemNative_WriteToNonblocking(intptr_t fd, const void* buffer, int32_t size)
{
    int32_t result;
    do {
        result = SystemNative_Write(fd, buffer, size);
    } while (result < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) && WaitForIo(fd, POLLOUT) > 0);
    return result;
}

int32_t SystemNative_CopyFile(intptr_t sourceFd, intptr_t destinationFd, int64_t sourceLength)
{
    if (sourceLength < 0) { errno = EINVAL; return -1; }
    uint8_t buffer[4096];
    while (sourceLength > 0)
    {
        int32_t size = sourceLength < (int64_t)sizeof(buffer) ? (int32_t)sourceLength : (int32_t)sizeof(buffer);
        int32_t count = SystemNative_Read(sourceFd, buffer, size);
        if (count < 0) { if (errno == EINTR) continue; return -1; }
        if (!count) { errno = EIO; return -1; }
        for (int32_t pos = 0; pos < count;)
        {
            int32_t written = SystemNative_Write(destinationFd, buffer + pos, count - pos);
            if (written < 0) { if (errno == EINTR) continue; return -1; }
            if (!written) { errno = EIO; return -1; }
            pos += written;
        }
        sourceLength -= count;
    }
    return 0;
}

void SystemNative_SysLog(SysLogPriority priority, const char* message, const char* arg1)
{
    (void)priority;
    const char* text = arg1 ? arg1 : message;
    if (text) svcOutputDebugString(text, strlen(text));
}
