// main calls exit() while another thread opens its first deep scope and is
// arming the scope stack's exit hook. A key the program makes in an atexit
// handler is never handed the thread's record.

ffi "c" import "inputs/exit_process.h"

import inputs::exit_bump::*

pub ffi "c" fn use_scopes() {
    nest(40)
}

fn main() -> i32 {
    unsafe {
        return exit_process_main(1)
    }
}

// --- lit wiring -----------------------------------------------------------
// The fixture's own __cxa_atexit replaces the C library's.
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s %S/inputs/exit_process.c -I %S --target=x86_64-linux-gnu -O2 -l dl -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: held
// CHECK-NEXT: ok
