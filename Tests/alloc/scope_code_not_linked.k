// A program that opens no allocator scope does not link the code that looks a
// block's owner up among the scopes, open or closed: free_raw, resize_raw and
// the containers reach it only through what opening a scope sets. 16-bit code
// has 64 KiB for all of its code. With a scope the same program links it.

import builtin::base::alloc::*

static arena:  [u8; 4096]
static cursor: usize

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cursor, align)
        cursor = at + size
        unsafe { return (&arena[0] as unsafe *u8) + at }
    }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Bump>(ptr, o, n, align)
    }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return cursor }
    pub static fn leave(m: usize) { cursor = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe { return (&arena[0] as unsafe *u8, (&arena[0] as unsafe *u8) + 4096) }
    }
}

@no_inline
fn work(n: usize) -> i32 {
    var v: [i32] = []
    for var i: usize = 0; i < n; i += 1 {
        v.push(1)
    }

    unsafe {
        var unsafe *p = @alloc(size: n, align: 8)
        p = @resize(size: n, new_size: n * 2, align: 8) p
        @free(size: n * 2, align: 8) p
    }

    return v.size() as i32
}

eval if defined!(WITH_SCOPE) {
    @set_scoped_allocator(Bump)
    fn run() -> i32 { return work(40) }
} else {
    fn run() -> i32 { return work(40) }
}

fn main() -> i32 { return run() - 40 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-objdump, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d %t.s %t.exe %t.scope
// RUN: %kairo %s --target=x86_64-linux-musl -Oz -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %objdump -t %t.exe | %FileCheck %s --check-prefix=NONE --implicit-check-not="alloc_raw10owner_scan" --implicit-check-not="alloc_raw10free_below" --implicit-check-not="alloc_raw10owned_" --implicit-check-not="alloc_raw12retired_" --implicit-check-not="alloc_raw14retired_"
// RUN: %kairo %s --target=x86_64-linux-musl -Oz -DWITH_SCOPE -o %t.scope --cache-dir %t.s
// RUN: %t.scope
// RUN: %objdump -t %t.scope | %FileCheck %s --check-prefix=SCOPE
// NONE: 9alloc_raw11free_scopedE
// SCOPE-DAG: 9alloc_raw10owner_scanE
// SCOPE-DAG: 9alloc_raw12retired_findE
