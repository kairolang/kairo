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
#include <windows.h>

#include <fcntl.h>
#include <io.h>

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

bool move_path(const char *from, size_t flen, const char *to, size_t tlen) {
    std::wstring f = widen(from, flen), t = widen(to, tlen);
    return MoveFileExW(f.c_str(), t.c_str(), MOVEFILE_WRITE_THROUGH) != 0;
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
