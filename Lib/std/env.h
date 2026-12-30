/* --- The Kairo Project --------------------------------- Lib/std/env.h --- *
 *
 *   The host side of std/env.k. The per-OS query differs in header and
 *   signature, and an ffi import names one header, so the C preprocessor
 *   chooses here, the way write.h chooses write(2)'s header.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
/* the 2 kernel32 calls exe_path needs, declared by hand cuz <windows.h> puts
 * all of Win32 (GetLastError, POINT, ...) in the scope of every module that
 * imports this header
 * sigs are the SDKs' (libloaderapi.h, stringapiset.h) w/ STRICT handles, the
 * default in mingw-w64 and the Windows SDK, so a unit that also includes
 * <windows.h> sees a compatible redecl
 * __stdcall only on i386, the SDKs drop it everywhere else too */
#if defined(__i386__)
#define KAIRO_STD_WINAPI __stdcall
#else
#define KAIRO_STD_WINAPI
#endif
#ifdef __cplusplus
extern "C" {
#endif
struct HINSTANCE__;
__declspec(dllimport) unsigned long KAIRO_STD_WINAPI GetModuleFileNameW(struct HINSTANCE__ *hModule,
                                                                      wchar_t *lpFilename,
                                                                      unsigned long nSize);
__declspec(dllimport) int KAIRO_STD_WINAPI WideCharToMultiByte(unsigned int CodePage, unsigned long dwFlags,
                                                             const wchar_t *lpWideCharStr, int cchWideChar,
                                                             char *lpMultiByteStr, int cbMultiByte,
                                                             const char *lpDefaultChar, int *lpUsedDefaultChar);
#ifdef __cplusplus
}
#endif
#undef KAIRO_STD_WINAPI
#elif defined(__APPLE__)
#include <limits.h>
#include <stdint.h>
/* <mach-o/dyld.h>'s signature; the header itself defines Mach-O's constants
 * (MH_MAGIC, SECTION_TYPE, ...) as macros in every module that imports this one,
 * and LLVM's headers, which declare the same names, do not parse after it */
#ifdef __cplusplus
extern "C"
#endif
int _NSGetExecutablePath(char *buf, uint32_t *bufsize);
#elif defined(__linux__)
#include <unistd.h>
#elif defined(__FreeBSD__) || defined(__NetBSD__)
#include <sys/types.h>
#include <sys/sysctl.h>
#endif

/* This executable's absolute path: UTF-8, '/'-separated on every host, in a
 * malloc'd block of *len bytes (not NUL-terminated; the length is the
 * contract). NULL with *len 0 when the OS will not say -- OpenBSD has no
 * query, wasm has no executable path -- and never a block with *len 0, so
 * the caller tests the length alone (Kairo has no null pointer to compare
 * against) and frees with free() when it is nonzero. */
static inline unsigned char *kstd_exe_path(size_t *len) {
    *len = 0;
#if defined(_WIN32)
    /* 32768 wide chars is the longest path Windows has (\\?\ form). */
    wchar_t *w = (wchar_t *)malloc(32768 * sizeof(wchar_t));
    if (w == NULL) { return NULL; }
    unsigned long wn = GetModuleFileNameW(NULL, w, 32768);
    if (wn == 0 || wn == 32768) { free(w); return NULL; }
    /* 65001 is CP_UTF8. */
    int n = WideCharToMultiByte(65001, 0, w, (int)wn, NULL, 0, NULL, NULL);
    if (n <= 0) { free(w); return NULL; }
    unsigned char *out = (unsigned char *)malloc((size_t)n);
    if (out == NULL) { free(w); return NULL; }
    WideCharToMultiByte(65001, 0, w, (int)wn, (char *)out, n, NULL, NULL);
    free(w);
    for (int i = 0; i < n; ++i) {
        if (out[i] == '\\') { out[i] = '/'; }
    }
    *len = (size_t)n;
    return out;
#elif defined(__APPLE__)
    char     buf[4096];
    uint32_t size = sizeof(buf);
    char     real[PATH_MAX];
    if (_NSGetExecutablePath(buf, &size) != 0) { return NULL; }
    if (realpath(buf, real) == NULL) { return NULL; }
    size_t n = strlen(real);
    if (n == 0) { return NULL; }
    unsigned char *out = (unsigned char *)malloc(n);
    if (out == NULL) { return NULL; }
    memcpy(out, real, n);
    *len = n;
    return out;
#elif defined(__linux__)
    char    buf[4096];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf));
    /* n == sizeof(buf) means it may have been cut short: refuse it. */
    if (n <= 0 || (size_t)n >= sizeof(buf)) { return NULL; }
    unsigned char *out = (unsigned char *)malloc((size_t)n);
    if (out == NULL) { return NULL; }
    memcpy(out, buf, (size_t)n);
    *len = (size_t)n;
    return out;
#elif defined(__FreeBSD__) || defined(__NetBSD__)
    char   buf[4096];
    size_t size = sizeof(buf);
#if defined(__FreeBSD__)
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PATHNAME, -1};
#else
    int mib[4] = {CTL_KERN, KERN_PROC_ARGS, -1, KERN_PROC_PATHNAME};
#endif
    if (sysctl(mib, 4, buf, &size, NULL, 0) == -1 || size == 0) { return NULL; }
    size_t n = strnlen(buf, size);
    if (n == 0) { return NULL; }
    unsigned char *out = (unsigned char *)malloc(n);
    if (out == NULL) { return NULL; }
    memcpy(out, buf, n);
    *len = n;
    return out;
#else
    return NULL;
#endif
}
