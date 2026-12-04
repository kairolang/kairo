// -fsanitize-thread on the default heap links (the sanitizer's operator new
// and malloc, mimalloc's only behind Kairo's own blocks) and reports a race
// on a heap block: two threads bump one malloc'd counter with nothing
// ordering them, while each also grows a Kairo array on mimalloc.

ffi "c" import "pthread.h"
ffi "c" import "stdlib.h"

static counter: unsafe *i32 = &null

// Many writes from each thread, so the two runs overlap: ThreadSanitizer
// reports a race only when it sees both accesses within its history.
fn bump() -> usize {
    var v: [i32]
    for var i = 0; i < 100000; i += 1 {
        unsafe { *counter += 1 }
        if i % 1000 == 0 {
            v.push(i)
        }
    }

    return v.size()
}

fn worker(arg: unsafe *void) -> unsafe *void {
    bump()
    return arg
}

fn main() -> i32 {
    unsafe { counter = malloc(4) as unsafe *i32 }
    unsafe { *counter = 0 }
    var tid: pthread_t
    unsafe { pthread_create(&tid as unsafe *pthread_t, &null, worker, &null) }
    bump()
    pthread_join(tid, &null)
    unsafe { free(counter as unsafe *void) }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: tsan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-thread --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe > %t.d/out.txt 2>&1; test $? -ne 0
// RUN: %FileCheck %s < %t.d/out.txt
// CHECK: WARNING: ThreadSanitizer: data race
// CHECK: of size 4
// CHECK: Location is heap block
