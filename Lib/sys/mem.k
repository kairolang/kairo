/// --- The Kairo Project ------------------------------ Lib/sys/mem.k --- ///
///
///   sys::mem: pages of address space, for an allocator's OS layer. Nothing
///   here allocates from a heap. Addresses are `usize`; turning one into a
///   pointer is the caller's unsafe step. On a target with no OS, and on
///   WebAssembly, the pages are blocks of the static heap: they are always
///   committed, readable and writable, and the protection calls do nothing.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::misc as posix_mman
}

eval if defined!(__linux__) {
    import os::linux::mman as linux_mman
    import os::linux::sys as linux_sys
    import os::posix::errno as posix_errno
}

eval if defined!(_WIN32) {
    import os::windows::winnt_misc as winnt
}

// The stack the toolchain fixes for the main thread and every thread it
// creates, in bytes: the driver's __KAIRO_STACK_SIZE__ when it defines one.
// 8 MiB on a hosted OS, 1 MiB on WebAssembly. A target with no OS keeps the
// stack its image or firmware gives, so it has no constant.
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__)
     || defined!(_WIN32) || defined!(__wasm__) {
    eval if !defined!(__KAIRO_STACK_SIZE__) {
        eval if defined!(__wasm__) {
            macro __KAIRO_STACK_SIZE__! { 1048576 }
        } else {
            macro __KAIRO_STACK_SIZE__! { 8388608 }
        }
    }

    /// The stack size the toolchain gives the main thread and every thread
    /// it creates: 8 MiB on Linux, macOS, the BSDs and Windows, 1 MiB on
    /// WebAssembly.
    pub eval STACK_SIZE: usize = __KAIRO_STACK_SIZE__!
}

/// What a range of pages allows.
pub enum Access derives u8 { None, Read, ReadWrite, ReadExec, ReadWriteExec }

/// The size of a page, in bytes.
//@ linux:   getauxval(AT_PAGESZ)
//@ posix:   getpagesize()
//@ windows: GetSystemInfo(out si) => si.dwPageSize as usize
//@ wasi:    => 65536
//@ else:    => 4096
pub inline fn page_size() -> usize

/// The alignment of what `reserve` and `map` return: the page size, except
/// on Windows, where it is 64 KiB.
//@ linux:   getauxval(AT_PAGESZ)
//@ posix:   getpagesize()
//@ windows: GetSystemInfo(out si) => si.dwAllocationGranularity as usize
//@ wasi:    => 65536
//@ else:    => 4096
pub inline fn granularity() -> usize

/// Reserves and commits `size` bytes, readable and writable and zeroed, in
/// one call. `size` is a multiple of the page size and not 0.
//@ linux:   mmap(null, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)
//@ posix:   mmap(null, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0) => unsafe (r as usize)
//@ windows: VirtualAlloc(null, size, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE) => unsafe (r as usize)
//@ else:    heap_map(size)
pub inline fn map(size: usize) panic(MemError!) -> usize

/// Reserves `size` bytes of address space with no access and no memory
/// behind them; `commit` makes a part usable. With no OS, and on
/// WebAssembly, the range is committed at once, as `map` does.
//@ linux:   mmap(null, size, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0)
//@ posix:   mmap(null, size, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0) => unsafe (r as usize)
//@ windows: VirtualAlloc(null, size, MEM_RESERVE, PAGE_NOACCESS) => unsafe (r as usize)
//@ else:    heap_map(size)
pub inline fn reserve(size: usize) panic(MemError!) -> usize

/// Makes `size` bytes at `addr`, inside a reservation, usable with `access`.
/// On Linux, macOS and the BSDs memory is found when a page is first
/// touched, so a later touch can fail where Windows fails here.
//@ posix:   mprotect(unsafe (addr as unsafe *void), size, prot_of(access))
//@ windows: VirtualAlloc(unsafe (addr as unsafe *void), size, MEM_COMMIT, page_of(access))
//@ else:    nop
pub inline fn commit(addr: usize, size: usize, access: Access) unsafe panic(MemError!)

/// Gives the memory behind `size` bytes at `addr` back and removes all
/// access; the range stays reserved.
//@ linux:   mmap(unsafe (addr as unsafe *void), size, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | MAP_FIXED, -1, 0)
//@ posix:   mmap(unsafe (addr as unsafe *void), size, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0)
//@ windows: VirtualFree(unsafe (addr as unsafe *void), size, MEM_DECOMMIT)
//@ else:    nop
pub inline fn decommit(addr: usize, size: usize) unsafe panic(MemError!)

/// Tells the OS the contents of `size` bytes at `addr` are no longer
/// needed. The range stays usable; it reads back as its old contents or as
/// zero.
//@ linux:   hand
//@ posix:   madvise(unsafe (addr as unsafe *void), size, MADV_FREE)
//@ windows: VirtualAlloc(unsafe (addr as unsafe *void), size, MEM_RESET, PAGE_READWRITE)
//@ else:    nop
pub inline fn discard(addr: usize, size: usize) unsafe panic(MemError!)

/// Releases a range `map` or `reserve` returned. On Windows `addr` and
/// `size` must be the whole range.
//@ posix:   munmap(unsafe (addr as unsafe *void), size)
//@ windows: VirtualFree(unsafe (addr as unsafe *void), 0, MEM_RELEASE)
//@ else:    heap_release(addr, size)
pub inline fn release(addr: usize, size: usize) unsafe panic(MemError!)

/// Changes what `size` committed bytes at `addr` allow.
//@ posix:   mprotect(unsafe (addr as unsafe *void), size, prot_of(access))
//@ windows: VirtualProtect(unsafe (addr as unsafe *void), size, page_of(access), out)
//@ else:    nop
pub inline fn protect(addr: usize, size: usize, access: Access) unsafe panic(MemError!)

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn prot_of(access: Access) -> i32 {
        if access == Access::Read {
            return posix_mman::PROT_READ
        }

        if access == Access::ReadWrite {
            return posix_mman::PROT_READ | posix_mman::PROT_WRITE
        }

        if access == Access::ReadExec {
            return posix_mman::PROT_READ | posix_mman::PROT_EXEC
        }

        if access == Access::ReadWriteExec {
            return posix_mman::PROT_READ | posix_mman::PROT_WRITE | posix_mman::PROT_EXEC
        }

        return posix_mman::PROT_NONE
    }
}

eval if defined!(__linux__) {
    // 0 not tried, 1 the kernel has MADV_FREE (4.5), 2 it does not
    priv static has_madv_free: u8 = 0

    priv fn discard_linux(addr: usize, size: usize) unsafe panic(MemError!) {
        const unsafe *p = unsafe (addr as unsafe *void)
        if has_madv_free != 2 {
            const r = unsafe linux_sys::madvise(p, size, linux_mman::MADV_FREE)
            if (r as usize) < cold::ERR_MIN {
                has_madv_free = 1
                return
            }

            // an older kernel does not know the advice and says EINVAL
            if has_madv_free == 1 || r != -(posix_errno::EINVAL as isize) {
                cold::mem_neg(r)
            }

            has_madv_free = 2
        }

        const r = unsafe linux_sys::madvise(p, size, posix_mman::MADV_DONTNEED)
        if (r as usize) >= cold::ERR_MIN {
            cold::mem_neg(r)
        }
    }
}

eval if defined!(_WIN32) {
    priv fn page_of(access: Access) -> u32 {
        if access == Access::Read {
            return winnt::PAGE_READONLY
        }

        if access == Access::ReadWrite {
            return winnt::PAGE_READWRITE
        }

        if access == Access::ReadExec {
            return winnt::PAGE_EXECUTE_READ
        }

        if access == Access::ReadWriteExec {
            return winnt::PAGE_EXECUTE_READWRITE
        }

        return winnt::PAGE_NOACCESS
    }
}
