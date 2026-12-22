// A scope guard kept on the heap is destroyed by a pthread key destructor in
// the last round of a thread's exit, after the scope stack's storage is gone:
// closing it does nothing, and the thread can still open scopes and allocate.

ffi "c" import "pthread.h"

import builtin::base::alloc::*
import inputs::exit_bump::*
import std::io::println

static late:   pthread_key_t
static outer:  usize         = 0
static inner:  usize         = 0
static rounds: usize         = 0

fn open() -> usize {
    return (@create(in: System) __builtin_set_scoped_allocator<Bump>()) as usize
}

fn close(guard: usize) {
    unsafe {
        @destroy(in: System) ((guard as unsafe *__builtin_set_scoped_allocator<Bump>) as *__builtin_set_scoped_allocator<Bump>)
    }
}

/// Sets its key again until the last round.
fn late_exit(value: unsafe *void) {
    unsafe {
        rounds = value as usize
        if rounds < 4 {
            pthread_setspecific(late, (rounds + 1) as unsafe *void)
            return
        }
    }

    // with the released scopes alone, then with a block of a new one out
    close(inner)
    keep()
    close(outer)

    nest(40)
    unsafe {
        var unsafe *g = @alloc(size: 48, align: 8)
        check(g != &null, "alloc")
        @free(size: 48, align: 8) g
    }
}

fn work(arg: unsafe *void) -> unsafe *void {
    outer = open()
    inner = open()
    nest(40)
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
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d %t.o2 %t.m %t.w %t.exe %t.musl %t.win.exe
// RUN: %kairo %s -I %S -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-musl && run-x86_64-linux-musl %{ %kairo %s -I %S --target=x86_64-linux-musl -O2 -o %t.musl --cache-dir %t.m && %t.musl | %FileCheck %s %}
// RUN: %if wine && sysroot-x86_64-windows-gnu %{ %kairo %s -I %S --target=x86_64-windows-gnu -O2 -o %t.win.exe --cache-dir %t.w && %wine %t.win.exe | %FileCheck %s %}
// CHECK: ok
