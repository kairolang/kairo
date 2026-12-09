/// --- The Kairo Project --------------------- Lib/sys/standin/heap.k --- ///
///
///   The address space of a target with no operating system: blocks of the
///   static heap (builtin's StaticHeap, a static buffer plus the regions the
///   target adds), or of the global heap where the os layer supplies the
///   runtime and StaticHeap is that heap's page source. There is no page
///   protection and nothing to give back to, so a mapping is committed and
///   readable and writable for its whole life.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::alloc_raw::System
import builtin::base::static_heap::StaticHeap
import module::error::*

eval if defined!(__wasm__) {
    import os::arch::cpu as arch_cpu

    priv static grows: bool = false

    // WebAssembly has one linear memory that only grows: the static heap
    // takes whole pages from it and reuses what is released.
    priv fn wasm_grow(min_bytes: usize) unsafe -> (unsafe *u8, usize) {
        const pages = (min_bytes + 65535) / 65536
        const was   = arch_cpu::memory_grow(pages)
        if was == (0 as usize) - 1 {
            return (&null, 0)
        }

        return (unsafe ((was * 65536) as unsafe *u8), pages * 65536)
    }
}

/// The alignment of every mapping: a page of the hosted targets, so code
/// that assumes page-aligned mappings holds here too.
pub eval PAGE: usize = 4096

// Where the os layer supplies the runtime (UEFI, x86 with no OS) and
// threads exist, StaticHeap is mimalloc's single-threaded page source, so a
// mapping is a block of the global heap (System) instead.
eval if defined!(__KAIRO_SYSTEM_STATIC_HEAP__) && !defined!(__kairo_env_code16__) {
    /// `size` bytes of the global heap, zeroed, aligned to PAGE. Raises
    /// `OutOfMemory` when the heap has no such block.
    pub fn heap_map(size: usize) panic(MemError!) -> usize {
        const unsafe *p = System::alloc_zeroed(size, PAGE)
        if p == &null {
            panic OutOfMemory { code: 0 }
        }

        return unsafe (p as usize)
    }

    /// Gives the block at `addr`, mapped with `size`, back to the global heap.
    pub fn heap_release(addr: usize, size: usize) {
        unsafe {
            System::free(addr as unsafe *u8, size, PAGE)
        }
    }
} else {
    /// `size` bytes of the static heap, zeroed, aligned to PAGE. Raises
    /// `OutOfMemory` when the heap has no such block.
    pub fn heap_map(size: usize) panic(MemError!) -> usize {
        eval if defined!(__wasm__) {
            if !grows {
                StaticHeap::set_grow(wasm_grow)
                grows = true
            }
        }

        const unsafe *p = StaticHeap::alloc_zeroed(size, PAGE)
        if p == &null {
            panic OutOfMemory { code: 0 }
        }

        return unsafe (p as usize)
    }

    /// Gives the block at `addr`, mapped with `size`, back to the static heap.
    pub fn heap_release(addr: usize, size: usize) {
        unsafe {
            StaticHeap::free(addr as unsafe *u8, size, PAGE)
        }
    }
}
