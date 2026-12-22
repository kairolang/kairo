// A thread's exit frees what its allocator scopes made the scope stack
// allocate: the list of closed scopes whose blocks are still out, and the
// chunks past the first. Counted in live heap blocks over threads run one
// after another, so the count must not follow the thread count. The blocks
// still out are their allocator's and are not freed.
//
// Shape 3 uses scopes again from a key destructor that runs after the thread's
// first release, so a later one frees those too. Shape 4 ends inside 40 scopes.

ffi "c" import "pthread.h"
ffi "c++" import "inputs/heap_blocks.h"

import inputs::exit_bump::*
import std::io::println

eval WARM:    i32 = 200
eval THREADS: i32 = 1000

static shape:     i32           = 0
static late:      pthread_key_t
static late_runs: i32           = 0

fn late_exit(value: unsafe *void) {
    var round: usize = 0
    unsafe {
        round = value as usize
    }

    // third round: after the scope stack's own release
    if round < 3 {
        unsafe {
            pthread_setspecific(late, (round + 1) as unsafe *void)
        }

        return
    }

    keep()
    nest(40)
    late_runs += 1
}

/// Ends the thread inside n open scopes, with one block left out of a closed
/// one.
@allocator(Bump)
fn exit_inside(n: i32) {
    if n > 1 {
        exit_inside(n - 1)
        return
    }

    keep()
    unsafe {
        pthread_exit(&null)
    }
}

fn work(arg: unsafe *void) -> unsafe *void {
    if shape == 1 || shape == 3 {
        keep()
    }

    if shape == 4 {
        exit_inside(40)
    }

    if shape >= 2 {
        nest(40)
    }

    if shape == 3 {
        unsafe {
            pthread_setspecific(late, 1usize as unsafe *void)
        }
    }

    return &null
}

fn run(k: i32) {
    shape = k
    var warm = 0usize
    for var i = 0; i < THREADS; i += 1 {
        var t: pthread_t
        unsafe {
            check(
                pthread_create(unsafe &t, &null, work, &null) == 0,
                "thread created",
            )

            pthread_join(t, &null)
        }

        if i == WARM {
            warm = heap_blocks()
        }
    }

    // a leak is at least one block a thread, 800 here
    var end = heap_blocks()
    check(end < warm + 100, f"shape {k}: {warm} heap blocks grew to {end}")
    println(f"shape {k}: bounded")
}

fn main() -> i32 {
    // before any scope, so the key is older than the scope stack's
    unsafe {
        check(pthread_key_create(unsafe &late, late_exit) == 0, "key")
    }

    run(1)
    run(2)
    run(3)
    // ends inside 40 scopes
    run(4)
    check(
        late_runs == THREADS,
        f"the late destructor ran in {late_runs} threads",
    )

    // one a nest: shape 2's, shape 3's and the late destructor's
    check(freed == 3 * THREADS, f"Bump frees: {freed}")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2 %t.m %t.w %t.exe %t.musl %t.win.exe
// RUN: %kairo %s -I %S -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-musl && run-x86_64-linux-musl %{ %kairo %s -I %S --target=x86_64-linux-musl -O2 -o %t.musl --cache-dir %t.m && %t.musl | %FileCheck %s %}
// RUN: %if wine && sysroot-x86_64-windows-gnu %{ %kairo %s -I %S --target=x86_64-windows-gnu -O2 -o %t.win.exe --cache-dir %t.w && %wine %t.win.exe | %FileCheck %s %}
// CHECK: shape 1: bounded
// CHECK: shape 2: bounded
// CHECK: shape 3: bounded
// CHECK: shape 4: bounded
// CHECK: ok
