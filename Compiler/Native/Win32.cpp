/* --- The Kairo Project ---------------------- Compiler/Native/Win32.cpp --- */
/*
 *   The one place the compiler includes <windows.h>: see Win32.hh.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 */
#include "Win32.hh"

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
// The headers declare FileIdInfo for Windows 8 and later alone. An older one
// refuses the query, and file_facts goes on without it.
#if !defined(_WIN32_WINNT) || _WIN32_WINNT < 0x0602
#undef _WIN32_WINNT
#define _WIN32_WINNT 0x0602
#endif
#include <windows.h>

#include <fcntl.h>
#include <io.h>

#include <cstring>
#include <cwchar>
#include <string>

namespace kairo::win32 {

static std::wstring widen(const char *s, size_t len) {
    if (len == 0) { return {}; }
    int n = MultiByteToWideChar(CP_UTF8, 0, s, static_cast<int>(len), nullptr, 0);
    if (n <= 0) { return {}; }
    std::wstring w(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, static_cast<int>(len), w.data(), n);
    return w;
}

bool read_file(const char *path, size_t len, unsigned char **data, size_t *size) {
    *data = nullptr;
    *size = 0;
    // UTF-8 -> UTF-16 for the W API; the narrow CreateFileA would read the bytes
    // in the ANSI code page.
    std::wstring w = widen(path, len);
    // Every share mode: the handle lives only for the read below, and an editor
    // or script that opens, rewrites or replaces the file meanwhile must not get
    // a sharing violation.
    HANDLE file = CreateFileW(w.c_str(), GENERIC_READ,
                              FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_SEQUENTIAL_SCAN,
                              nullptr);
    if (file == INVALID_HANDLE_VALUE) { return false; }
    LARGE_INTEGER fsize;
    if (!GetFileSizeEx(file, &fsize) || fsize.QuadPart < 0
        || static_cast<unsigned long long>(fsize.QuadPart) >= static_cast<unsigned long long>(SIZE_MAX)) {
        CloseHandle(file);
        return false;
    }
    static unsigned char empty[1] = {0};
    if (fsize.QuadPart == 0) {
        CloseHandle(file);
        *data = empty;
        return true;
    }
    // Copied, not mapped: Windows refuses to truncate or overwrite a file while
    // a view of it is open (ERROR_USER_MAPPED_FILE), so a mapping held for the
    // whole compile would block every save of that file. VirtualAlloc memory is
    // zero-filled, which gives the terminating byte clang's buffers require.
    size_t want = static_cast<size_t>(fsize.QuadPart);
    auto *mem = static_cast<unsigned char *>(
        VirtualAlloc(nullptr, want + 1, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
    if (mem == nullptr) {
        CloseHandle(file);
        return false;
    }
    // A file that shrank since the size was taken ends the copy early; one that
    // grew is cut at that size.
    size_t got = 0;
    while (got < want) {
        size_t left = want - got;
        DWORD chunk = left > (1u << 30) ? (1u << 30) : static_cast<DWORD>(left);
        DWORD n = 0;
        if (!ReadFile(file, mem + got, chunk, &n, nullptr)) {
            VirtualFree(mem, 0, MEM_RELEASE);
            CloseHandle(file);
            return false;
        }
        if (n == 0) { break; }
        got += n;
    }
    CloseHandle(file);
    if (got == 0) {
        VirtualFree(mem, 0, MEM_RELEASE);
        *data = empty;
        return true;
    }
    *data = mem;
    *size = got;
    return true;
}

void free_file(void *data) {
    if (data) { VirtualFree(data, 0, MEM_RELEASE); }
}

namespace {
// Opened for its metadata only, so no sharing mode of another process refuses it;
// BACKUP_SEMANTICS is what lets a directory be opened.
HANDLE open_for_facts(const char *path, size_t len) {
    std::wstring w = widen(path, len);
    return CreateFileW(w.c_str(), FILE_READ_ATTRIBUTES,
                       FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                       OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
}

// 100 ns ticks since 1601 to nanoseconds since 1970; 0 for a time before that,
// and for the 0 a file system without the time reports.
unsigned long long unix_ns(LARGE_INTEGER t) {
    const long long epoch = 116444736000000000LL;
    return t.QuadPart <= epoch ? 0 : static_cast<unsigned long long>(t.QuadPart - epoch) * 100;
}
}  // namespace

void file_facts(const char *path, size_t len, unsigned long long *dev, unsigned long long *ino,
                unsigned long long *size, unsigned long long *mtime, unsigned long long *ctime,
                unsigned *kind) {
    HANDLE h = open_for_facts(path, len);
    if (h == INVALID_HANDLE_VALUE) { return; }
    BY_HANDLE_FILE_INFORMATION info;
    FILE_BASIC_INFO basic;
    FILE_ID_INFO id;
    if (GetFileInformationByHandle(h, &info)
        && GetFileInformationByHandleEx(h, FileBasicInfo, &basic, sizeof(basic))) {
        *dev   = info.dwVolumeSerialNumber;
        *ino   = (static_cast<unsigned long long>(info.nFileIndexHigh) << 32) | info.nFileIndexLow;
        // ReFS has 128-bit file ids, whose halves are both small numbers and
        // of which nFileIndex is a cut; the high half is 0 on NTFS. FAT has
        // no FileIdInfo.
        if (GetFileInformationByHandleEx(h, FileIdInfo, &id, sizeof(id))) {
            unsigned long long half[2];
            memcpy(half, &id.FileId, sizeof(half));
            *dev = id.VolumeSerialNumber;
            *ino = half[0] ^ (half[1] * 0x9e3779b97f4a7c15ULL);
        }
        *size  = (static_cast<unsigned long long>(info.nFileSizeHigh) << 32) | info.nFileSizeLow;
        *mtime = unix_ns(basic.LastWriteTime);
        *ctime = unix_ns(basic.ChangeTime);
        *kind  = (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ? 2 : 1;
    }
    CloseHandle(h);
}

bool is_dir_link(const char *path, size_t len) {
    WIN32_FIND_DATAW found;
    HANDLE h = FindFirstFileW(widen(path, len).c_str(), &found);
    if (h == INVALID_HANDLE_VALUE) { return false; }
    FindClose(h);
    // a name surrogate stands for another file; a cloud placeholder does not
    return (found.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0
           && IsReparseTagNameSurrogate(found.dwReserved0);
}

bool on_local_fs(const char *path, size_t len) {
    HANDLE h = open_for_facts(path, len);
    if (h == INVALID_HANDLE_VALUE) { return false; }
    // the query succeeds only for a file reached through a network redirector
    FILE_REMOTE_PROTOCOL_INFO remote;
    bool local = !GetFileInformationByHandleEx(h, FileRemoteProtocolInfo, &remote, sizeof(remote));
    wchar_t name[16] = {0};
    local = local
            && GetVolumeInformationByHandleW(h, nullptr, 0, nullptr, nullptr, nullptr, name, 16)
            && (wcscmp(name, L"NTFS") == 0 || wcscmp(name, L"ReFS") == 0);
    CloseHandle(h);
    return local;
}

// An absolute path as long as the plain form allows, or longer, in the form
// without that limit; it takes no '/'.
static std::wstring widen_long(const char *s, size_t len) {
    std::wstring w = widen(s, len);
    if (w.size() < MAX_PATH || w[1] != L':') { return w; }
    for (wchar_t &c : w) {
        if (c == L'/') { c = L'\\'; }
    }
    return L"\\\\?\\" + w;
}

unsigned long replace_file(const char *from, size_t from_len, const char *to, size_t to_len) {
    std::wstring f = widen_long(from, from_len), t = widen_long(to, to_len);
    // no flag: an access list that cannot be kept is a failure
    return ReplaceFileW(t.c_str(), f.c_str(), nullptr, 0, nullptr, nullptr) ? 0 : GetLastError();
}

void console_utf8() {
    SetConsoleOutputCP(CP_UTF8);
    SetConsoleCP(CP_UTF8);
}

void stdio_binary() {
    (void)_setmode(0, _O_BINARY);
    (void)_setmode(1, _O_BINARY);
    (void)_setmode(2, _O_BINARY);
}

bool enable_vt_stderr(int *cols) {
    HANDLE h = GetStdHandle(STD_ERROR_HANDLE);
    DWORD mode = 0;
    if (h == INVALID_HANDLE_VALUE || !GetConsoleMode(h, &mode)) { return false; }
    if (!(mode & ENABLE_VIRTUAL_TERMINAL_PROCESSING) &&
        !SetConsoleMode(h, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING)) {
        return false;
    }
    CONSOLE_SCREEN_BUFFER_INFO info;
    if (GetConsoleScreenBufferInfo(h, &info)) { *cols = info.srWindow.Right - info.srWindow.Left + 1; }
    return true;
}

namespace {
struct ThreadStart {
    void (*fn)(void *);
    void *arg;
};

// A named WINAPI function, not a lambda: CreateThread takes a __stdcall routine, and a
// captureless lambda converts only to the default (__cdecl) convention, which differs
// on i686.
DWORD WINAPI thread_start(LPVOID raw) {
    auto *p = static_cast<ThreadStart *>(raw);
    p->fn(p->arg);
    delete p;
    return 0;
}
}  // namespace

bool spawn_thread(void (*fn)(void *), void *arg, size_t stack_bytes) {
    auto *s = new ThreadStart{fn, arg};
    HANDLE h = CreateThread(nullptr, stack_bytes, thread_start, s,
                            STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
    if (h == nullptr) {
        delete s;
        return false;
    }
    CloseHandle(h);
    return true;
}

bool run_on_thread(void (*fn)(void *), void *arg, size_t stack_bytes) {
    auto *s = new ThreadStart{fn, arg};
    HANDLE h = CreateThread(nullptr, stack_bytes, thread_start, s,
                            STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
    if (h == nullptr) {
        delete s;
        return false;
    }
    WaitForSingleObject(h, INFINITE);
    CloseHandle(h);
    return true;
}

}  // namespace kairo::win32
#endif  // _WIN32
