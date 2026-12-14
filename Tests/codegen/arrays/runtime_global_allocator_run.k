// With no scoped allocator open, a runtime array that does not fit the
// stack draws its block from the global allocator, and gives it back when
// the array's scope ends. A failed request takes the global allocator's
// out-of-memory path: the program's `@oom_handler` runs, and `true` has the
// block asked for again. The counts are taken around the one call, so what
// the rest of the program allocates is not counted.

import builtin::base::alloc::*
import std::io

static counting:   bool = false
static allocs:     i32  = 0
static frees:      i32  = 0
static fails_left: i32  = 0
static handled:    i32  = 0

class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if counting && size >= 1048576 {
            allocs += 1
            if fails_left > 0 {
                fails_left -= 1
                return &null
            }
        }

        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        if counting && size >= 1048576 {
            frees += 1
        }

        System::free(ptr, size, align)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return System::realloc(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return System::alloc_zeroed(size, align)
    }
}

@set_global_allocator(Counting)

@oom_handler
fn on_oom(size: usize, align: usize) -> bool {
    handled += 1
    return true
}

@no_inline
fn total(n: usize) -> usize {
    var a: [u8; n]
    return a.size()
}

fn main() -> i32 {
    counting   = true
    fails_left = 1
    var t = total(1 << 20)
    counting = false
    io::println(f"{t} {allocs} {frees} {handled} {fails_left}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1048576 2 1 1 0
