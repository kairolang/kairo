// Compiled on its own by main.k: the program's global allocator, which counts,
// and its crash and signal handlers

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

import builtin::base::alloc::*

static open: i64 = 0
static made: i32 = 0

class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        made += 1
        open += 1
        return System::alloc(size, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        made += 1
        open += 1
        return System::alloc_zeroed(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        open -= 1
        System::free(ptr, size, align)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return System::realloc(ptr, o, n, align)
    }
}

@global_allocator(Counting)

pub fn report() {
    unsafe {
        printf(
            "allocator called: %d, still open: %ld\n",
            (made > 0) as i32,
            open,
        )

        fflush(&null)
    }
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        printf("crash handler: %.*s\n", len as i32, msg as unsafe *const u8)
        fflush(&null)
        _Exit(7)
    }
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        printf("signal handler: %d\n", signal)
        fflush(&null)
        _Exit(8)
    }
}
