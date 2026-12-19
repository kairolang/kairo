// `@handler(crash)`: a crash calls the program's function with the message
// bytes and the exit status in place of the runtime's own end. This one
// prints the message its own way and leaves with a status of its choosing.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        printf("handler: %.*s (%d)\n", len as i32, msg as unsafe *const u8, code)
        fflush(&null)
        _Exit(7)
    }
}

fn main() -> i32 {
    crash!("boom")
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe 2>&1; echo "status $?"; } | %FileCheck %s
// CHECK: handler: {{.*}}boom{{.*}} (134)
// CHECK-NOT: kairo:
// CHECK: status 7
