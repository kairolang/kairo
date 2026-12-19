// `@handler(oom)` returning bool: `true` has the allocation tried again, and
// `false` goes on to the default out-of-memory crash. Flaky fails its first
// three requests; the handler runs once for each and the fourth try gives
// the block. Built with GIVE_UP the handler answers false at the first
// failure: the program prints the default message and exits with 134.

import builtin::base::alloc::*

static fails_left: i32 = 3
static handled:    i32 = 0

class Flaky {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if fails_left > 0 {
            fails_left -= 1
            return &null
        }

        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        System::free(ptr, size, align)
    }
}

@handler(oom)
fn on_oom(size: usize, align: usize) -> bool {
    handled += 1
    eval if defined!(GIVE_UP) {
        return false
    } else {
        return true
    }
}

fn main() -> i32 {
    var *p  = @create(in: Flaky) i32(41)
    var got = *p + 1
    @destroy(in: Flaky) p
    if got != 42 || handled != 3 || fails_left != 0 {
        return 1
    }

    return 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe %t.gu.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
// RUN: %kairo %s -DGIVE_UP -o %t.gu.exe --cache-dir %t.d
// RUN: { %t.gu.exe 2>&1; echo "status $?"; } | %FileCheck %s
// CHECK: kairo: out of memory
// CHECK: status 134
