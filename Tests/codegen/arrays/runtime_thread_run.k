// A `thread` runtime array: one per thread, built on the thread's first use
// with the extent read then; each thread sees its own elements.

ffi "c" import "pthread.h"

import std::io

var asked: i64 = 0
var theirs: i32 = 0

@no_inline
fn workers() -> usize {
    asked += 1
    return 6
}

thread slots: [i32; workers()]

fn fill(k: i32) -> i32 {
    for i in 0..slots.size() {
        slots[i] += k
    }

    var s: i32 = 0
    for x in slots {
        s += x
    }

    return s
}

fn worker(arg: unsafe *void) -> unsafe *void {
    theirs = fill(10)
    return arg
}

fn main() -> i32 {
    var mine = fill(1)
    var tid: pthread_t
    unsafe { pthread_create(&tid as unsafe *pthread_t, &null, worker, &null) }
    pthread_join(tid, &null)
    var again = fill(1)
    io::println(f"{mine} {theirs} {again} {slots.size()} {asked}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 6 60 12 6 2
