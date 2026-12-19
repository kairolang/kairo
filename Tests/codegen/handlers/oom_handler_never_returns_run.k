// An `@handler(oom)` that never returns: the allocation that failed is not
// tried again and the default out-of-memory message is not printed; the
// program ends the handler's own way. Never gives no block at all.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

class Never {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
}

@handler(oom)
@no_warn(SC391W)
fn on_oom(size: usize, align: usize) -> ! {
    unsafe {
        printf("handler: no %d bytes at %d\n", size as i32, align as i32)
        fflush(&null)
        _Exit(9)
    }
}

fn main() -> i32 {
    var *p = @create(in: Never) i64(41i64)
    return *p as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe 2>&1; echo "status $?"; } | %FileCheck %s
// CHECK: handler: no 8 bytes at 8
// CHECK-NOT: kairo:
// CHECK: status 9
