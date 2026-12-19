// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// Run on a clean portable Eden SD. No runtime or System.Native is linked.
#include <switch.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define REQUIRE(condition) do { if (!(condition)) { \
    fprintf(stderr, "NX.FS.NATIVE FAIL line=%d errno=%d\n", __LINE__, errno); return 1; } } while (0)

int main(void)
{
    consoleDebugInit(debugDevice_SVC);
    setvbuf(stderr, NULL, _IONBF, 0);
    FsFileSystem* sd = fsdevGetDeviceFileSystem("sdmc");
    REQUIRE(sd);
    s64 total = -1, available = -1;
    Result a = fsFsGetTotalSpace(sd, "/", &total);
    Result b = fsFsGetFreeSpace(sd, "/", &available);
    fprintf(stderr, "NX.FS.NATIVE space rc=%x/%x total=%lld free=%lld\n", a, b, (long long)total, (long long)available);
    REQUIRE(R_SUCCEEDED(a) && R_SUCCEEDED(b) && total > 0 && available >= 0 && available <= total);

    REQUIRE(R_SUCCEEDED(romfsInit()));
    char contents[32] = {0};
    FILE* probe = fopen("romfs:/probe.txt", "r");
    REQUIRE(probe && fgets(contents, sizeof(contents), probe) && fclose(probe) == 0);
    contents[strcspn(contents, "\r\n")] = 0;
    REQUIRE(!strcmp(contents, "libnx-storage"));
    REQUIRE(R_SUCCEEDED(romfsExit()));
    fprintf(stderr, "NX.FS.NATIVE romfs mounted, contents matched, unmounted\n");

    // The symbols exist in newlib but its generic helper can fail with ENOSYS.
    char temporary[] = "sdmc:/newlib-XXXXXX";
    char* created = mkdtemp(temporary);
    fprintf(stderr, "NX.FS.NATIVE mkdtemp=%d errno=%d\n", created != NULL, created ? 0 : errno);
    if (created) REQUIRE(rmdir(created) == 0);
    const char directory[] = "sdmc:/storage-control";
    REQUIRE(mkdir(directory, 0700) == 0);
    char path[96];
    snprintf(path, sizeof(path), "%s/probe-XXXXXX.tmp", directory);
    int file = mkstemps(path, 4);
    fprintf(stderr, "NX.FS.NATIVE mkstemps=%d errno=%d\n", file >= 0, file >= 0 ? 0 : errno);
    if (file < 0)
    {
        snprintf(path, sizeof(path), "%s/exclusive.tmp", directory);
        file = open(path, O_CREAT | O_EXCL | O_RDWR, 0600);
    }
    REQUIRE(file >= 0);
    REQUIRE(write(file, "ok", 2) == 2 && close(file) == 0);
    struct stat info;
    REQUIRE(stat(path, &info) == 0 && info.st_size == 2);
    fprintf(stderr, "NX.FS.NATIVE modified=%lld inode=%llu\n", (long long)info.st_mtime, (unsigned long long)info.st_ino);
    if (hosversionAtLeast(3, 0, 0))
    {
        FsTimeStampRaw stamps = {0};
        Result rc = fsFsGetFileTimeStampRaw(sd, path + 5, &stamps);
        fprintf(stderr, "NX.FS.NATIVE raw rc=%x valid=%d modified=%llu\n", rc, stamps.is_valid,
                (unsigned long long)stamps.modified);
    }
    errno = 0;
    int duplicate = open(path, O_CREAT | O_EXCL | O_RDWR, 0600);
    fprintf(stderr, "NX.FS.NATIVE duplicate fd=%d errno=%d\n", duplicate, errno);
    REQUIRE(duplicate < 0 && errno == EEXIST);
    REQUIRE(unlink(path) == 0 && rmdir(directory) == 0);
    fprintf(stderr, "NX.FS.NATIVE PASS exit=0\n");
    return 0;
}
