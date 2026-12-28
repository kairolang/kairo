// A function that reads an atomic is not marked pure or const for the
// optimizer, so a loop that waits for another thread's store reads the place on
// every turn and ends.

ffi "c++" import "thread"

import cxx::std::thread as Thread
import std::io::println

@no_inline
fn flag(p: *atomic i64) -> i64 {
    return *p
}

@no_inline
fn called(p: *atomic i64) -> i64 {
    return p->load(.Acquire)
}

fn main() -> i32 {
    var ready: atomic i64 = 0
    var seen:  atomic i64 = 0
    var waits = Thread(
        fn () |*ready, *seen| {
            seen->store(1)
            while flag(ready) == 0 { }
            while called(ready) == 1 { }
            seen->store(2)
        },
    )

    while flag(&seen) == 0 { }
    ready.store(1)
    ready.store(2, .Release)
    waits.join()
    println(f"{flag(&seen)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux || host-darwin
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --print-ir-no-deps --cache-dir %t.d/c | grep -E 'noinline.* (flag|called)\(' | %FileCheck %s --check-prefix=CXX --implicit-check-not='(pure)' --implicit-check-not='(const)'
// CXX: flag(
// CXX: called(
// RUN: %kairo %s -O2 -o %t.d/a.exe --cache-dir %t.d/c
// RUN: %t.d/a.exe | %FileCheck %s --match-full-lines
// CHECK: 2
