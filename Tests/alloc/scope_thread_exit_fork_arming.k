// fork() while another thread is arming the scope stack's exit hook. The child
// arms it again, and its exit() ends the hook for good: a thread that opens its
// first deep scope after that never hands its record to a key the program made
// in an atexit handler.

ffi "c" import "inputs/exit_process.h"

import inputs::exit_bump::*

pub ffi "c" fn use_scopes() {
    nest(40)
}

fn main() -> i32 {
    unsafe {
        return exit_process_main(2)
    }
}

// --- lit wiring -----------------------------------------------------------
// glibc only: musl's pthread_once waits in the child for the thread that the
// fork left behind.
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s %S/inputs/exit_process.c -I %S --target=x86_64-linux-gnu -O2 -l dl -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: held
// CHECK-NEXT: ok
