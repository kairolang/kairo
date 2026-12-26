// `@handler(signal)`: a program that ends itself by a signal
// (`__builtin_signal`) calls the program's function with the message bytes
// and the signal number in place of raising it. This one prints both and
// leaves with a status of its choosing; SIGTERM is not delivered.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        printf("handler: %.*s (%d)\n", len as i32, msg as unsafe *const u8, signal)
        fflush(&null)
        _Exit(5)
    }
}

fn main() -> i32 {
    var m = "stop"
    __builtin_signal(m.data(), m.size(), SignalNumber::SIGTERM)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe 2>&1; echo "status $?"; } | %FileCheck %s
// CHECK: handler: stop (15)
// CHECK: status 5
