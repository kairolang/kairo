// A runtime array's heap block that the scoped allocator in effect cannot
// give takes that allocator's out-of-memory path: the program's
// `@oom_handler` runs, and `true` has the block asked for again from the
// same allocator. Failing fails its first two requests, so the handler runs
// twice and the third request gives the block. Built with GIVE_UP the
// handler answers false: the program prints the default message and exits
// with 134, without reaching the print.

import builtin::base::alloc::*
import std::io

static arena:      [u8; 2097152]
static cursor:     usize = 0
static allocs:     i32   = 0
static frees:      i32   = 0
static fails_left: i32   = 2
static handled:    i32   = 0

fn bump(size: usize, align: usize) -> unsafe *u8 {
    allocs += 1
    if fails_left > 0 {
        fails_left -= 1
        return &null
    }

    var at = align_up(cursor, align)
    cursor = at + size
    unsafe { return (&arena[0] as unsafe *u8) + at }
}

class Failing {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return bump(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { frees += 1 }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return bump(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return bump(size, align) }
    pub static fn enter() -> usize { return cursor }
    pub static fn leave(m: usize) { cursor = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe { return (&arena[0] as unsafe *u8, (&arena[0] as unsafe *u8) + 2097152) }
    }
}

@oom_handler
fn on_oom(size: usize, align: usize) -> bool {
    handled += 1
    eval if defined!(GIVE_UP) {
        return false
    } else {
        return true
    }
}

@no_inline
fn total(n: usize) -> usize {
    var a: [u8; n]
    return a.size()
}

fn main() -> i32 {
    var t: usize = 0
    @set_scoped_allocator(Failing) {
        t = total(1 << 20)
    }

    io::println(f"{t} {allocs} {frees} {handled} {fails_left}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe %t.gu.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -DGIVE_UP -o %t.gu.exe --cache-dir %t.d
// RUN: { %t.gu.exe 2>&1; echo "status $?"; } | %FileCheck %s --check-prefix=GIVEUP
// CHECK: 1048576 3 1 2 0
// GIVEUP-NOT: 1048576
// GIVEUP: kairo: out of memory
// GIVEUP: status 134
