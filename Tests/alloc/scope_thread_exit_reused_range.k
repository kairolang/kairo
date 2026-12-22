// After the last round of a thread's exit, a destructor grows a block that
// outlived its scope, and the heap serves it from memory another closed scope's
// allocator gave back: the new block is the heap's, not that allocator's.

ffi "c" import "pthread.h"

import builtin::base::alloc::*
import inputs::exit_bump::*
import std::io::println

eval SLAB: usize = 4096

static slab:       usize = 0
static slab_frees: i32   = 0

/// One block at the start of a slab that comes from the heap.
class Slab {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        unsafe {
            return slab as unsafe *u8
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        slab_frees += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Slab::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            var unsafe *lo = slab as unsafe *u8
            return (lo, lo + SLAB)
        }
    }
}

@allocator(Slab)
fn keep_slab() -> usize {
    return @alloc(size: 64, align: 8) as usize
}

static late:   pthread_key_t
static block:  usize         = 0
static rounds: usize         = 0
static reused: bool          = false

/// Sets its key again until the last round.
fn late_exit(value: unsafe *void) {
    unsafe {
        rounds = value as usize
        if rounds < 4 {
            pthread_setspecific(late, (rounds + 1) as unsafe *void)
            return
        }

        slab = System::alloc(SLAB, 16) as usize
        keep_slab()
        System::free(slab as unsafe *u8, SLAB, 16)

        // the block stays with Bump, so each call grows it again; what the
        // heap hands out elsewhere is kept, and the slab's turn comes
        for var i = 0; i < 100000 && !reused; i += 1 {
            var unsafe *q = @resize(size: 64, new_size: SLAB, align: 8) (block as unsafe *u8)
            check(q != &null, "resize")
            if q as usize >= slab && q as usize < slab + SLAB {
                reused = true
                @free(size: SLAB, align: 8) q
            }
        }
    }
}

fn work(arg: unsafe *void) -> unsafe *void {
    block = keep()
    unsafe {
        pthread_setspecific(late, 1usize as unsafe *void)
    }

    return &null
}

fn main() -> i32 {
    // the scope stack's key is made here, before the test's own: its
    // destructor runs first in every round
    nest(40)

    unsafe {
        check(pthread_key_create(unsafe &late, late_exit) == 0, "key")
        var t: pthread_t
        check(
            pthread_create(unsafe &t, &null, work, &null) == 0,
            "thread created",
        )

        pthread_join(t, &null)
    }

    check(rounds == 4, f"the destructor ran {rounds} rounds")
    check(reused, "the heap never handed the slab's memory out again")
    check(slab_frees == 0, "a heap block was freed to the slab's allocator")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d %t.o2 %t.m %t.exe %t.musl
// RUN: %kairo %s -I %S -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-musl && run-x86_64-linux-musl %{ %kairo %s -I %S --target=x86_64-linux-musl -O2 -o %t.musl --cache-dir %t.m && %t.musl | %FileCheck %s %}
// CHECK: ok
