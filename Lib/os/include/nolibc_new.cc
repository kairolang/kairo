/* --- The Kairo Project ------------------- Lib/os/include/nolibc_new.cc --- *
 *
 *   The C++ allocation functions of a target whose os layer stands in for a
 *   C library (UEFI, x86 with no OS), over the runtime's heap (nolibc_rt.c).
 *   A coroutine frame is allocated with the nothrow form. The plain form
 *   cannot report a failure without exceptions, so it crashes.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <new>
#include <stdlib.h>

extern "C" [[noreturn]] void kairo_rt_crash(const unsigned char *msg, size_t len) noexcept;

static void *os_nolibc_new(size_t size) {
    void *p = malloc(size ? size : 1);
    if (!p) {
        static const char msg[] = "kairo: out of memory";
        kairo_rt_crash(reinterpret_cast<const unsigned char *>(msg), sizeof msg - 1);
    }
    return p;
}

void *operator new(std::size_t size) { return os_nolibc_new(size); }
void *operator new[](std::size_t size) { return os_nolibc_new(size); }
void *operator new(std::size_t size, const std::nothrow_t &) noexcept { return malloc(size ? size : 1); }
void *operator new[](std::size_t size, const std::nothrow_t &) noexcept { return malloc(size ? size : 1); }
void  operator delete(void *p) noexcept { free(p); }
void  operator delete[](void *p) noexcept { free(p); }
void  operator delete(void *p, std::size_t) noexcept { free(p); }
void  operator delete[](void *p, std::size_t) noexcept { free(p); }
