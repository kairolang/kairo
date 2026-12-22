// A thread that ends inside 40 open scopes has its current chunk past the
// first, on the heap. The release in the last round of its exit frees that
// chunk, and a key destructor that runs after it still frees, allocates and
// opens scopes: from the thread's first chunk, never from the freed one.
//
// MIMALLOC_PURGE_DELAY=0 gives freed pages back to the system at once, so a
// read of the freed chunk faults instead of finding its old contents.

ffi "c" import "pthread.h"

import builtin::base::alloc::*
import inputs::exit_bump::*
import std::io::println

static late:   pthread_key_t
static block:  usize         = 0
static rounds: usize         = 0

/// Sets its key again until the last round.
fn late_exit(value: unsafe *void) {
    unsafe {
        rounds = value as usize
        if rounds < 4 {
            pthread_setspecific(late, (rounds + 1) as unsafe *void)
            return
        }

        @free(size: 64, align: 8) (block as unsafe *u8)
        var unsafe *g = @alloc(size: 48, align: 8)
        check(g != &null, "alloc")
        @free(size: 48, align: 8) g
    }

    nest(40)
}

@allocator(Bump)
fn exit_inside(n: i32) {
    if n > 1 {
        exit_inside(n - 1)
        return
    }

    block = keep()
    unsafe {
        pthread_setspecific(late, 1usize as unsafe *void)
        pthread_exit(&null)
    }
}

fn work(arg: unsafe *void) -> unsafe *void {
    exit_inside(40)
    return &null
}

fn main() -> i32 {
    // the scope stack's key is made here, before the test's own: its
    // destructor runs first in every round
    nest(40)
    check(freed == 1, "main's nest")

    unsafe {
        check(pthread_key_create(unsafe &late, late_exit) == 0, "key")
        var t: pthread_t
        check(
            pthread_create(unsafe &t, &null, work, &null) == 0,
            "thread created",
        )

        pthread_join(t, &null)
    }

    // the block stays with Bump, the destructor's nest freed its own
    check(rounds == 4, f"the destructor ran {rounds} rounds")
    check(freed == 2, f"Bump frees: {freed}")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d %t.o2 %t.m %t.exe %t.musl
// RUN: %kairo %s -I %S -o %t.exe --cache-dir %t.d
// RUN: env MIMALLOC_PURGE_DELAY=0 %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O2 -o %t.exe --cache-dir %t.o2
// RUN: env MIMALLOC_PURGE_DELAY=0 %t.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-musl && run-x86_64-linux-musl %{ %kairo %s -I %S --target=x86_64-linux-musl -O2 -o %t.musl --cache-dir %t.m && env MIMALLOC_PURGE_DELAY=0 %t.musl | %FileCheck %s %}
// CHECK: ok
