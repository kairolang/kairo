// Two threads writing one global with nothing ordering them, built with
// -fsanitize-thread, get ThreadSanitizer's data race report and its nonzero
// exit status. --heaplib=libc: mimalloc's operator new clashes with the
// runtime's at the link under the default heap.

ffi "c" import "pthread.h"

static counter: i32 = 0

// Each thread writes many times, so the two runs overlap: ThreadSanitizer
// reports a race only when it sees both accesses within its history.
fn bump() {
    for var i = 0; i < 100000; i += 1 {
        counter += 1
    }
}

fn worker(arg: unsafe *void) -> unsafe *void {
    bump()
    return arg
}

fn main() -> i32 {
    var tid: pthread_t
    unsafe { pthread_create(&tid as unsafe *pthread_t, &null, worker, &null) }
    bump()
    pthread_join(tid, &null)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: tsan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-thread --heaplib=libc --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe > %t.d/out.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s < %t.d/out.txt
// CHECK: WARNING: ThreadSanitizer: data race
// CHECK: Write of size 4
