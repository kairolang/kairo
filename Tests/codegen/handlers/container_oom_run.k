// A container that cannot get its block runs the out-of-memory path, as
// `@create` does: the program's `@oom_handler` is called, and `true` has the
// allocation tried again. Flaky is the global allocator and fails as many
// requests as `fails_left` says: a vector's first block, a map's first
// block, and a vector growing the block it has each wait for the handler
// and then go on with the block.

import builtin::base::alloc::*

static fails_left: i32 = 0
static handled:    i32 = 0

class Flaky {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if fails_left > 0 {
            fails_left -= 1
            return &null
        }

        return System::alloc(size, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        if fails_left > 0 {
            fails_left -= 1
            return &null
        }

        return System::alloc_zeroed(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        System::free(ptr, size, align)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        if fails_left > 0 {
            fails_left -= 1
            return &null
        }

        return System::realloc(ptr, o, n, align)
    }
}

@set_global_allocator(Flaky)

@oom_handler
fn on_oom(size: usize, align: usize) -> bool {
    handled += 1
    return true
}

fn main() -> i32 {
    var v: [i32]
    fails_left = 2
    v.push(7)
    if handled != 2 || fails_left != 0 || v[0] != 7 {
        return 1
    }

    var m: {i32: i32}
    fails_left = 3
    m[1] = 10
    if handled != 5 || fails_left != 0 || m[1] != 10 {
        return 2
    }

    fails_left = 1
    for var i: i32 = 0; i < 100; ++i {
        v.push(i)
    }

    if handled != 6 || fails_left != 0 || v.size() != 101 || v[100] != 99 {
        return 3
    }

    return 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
