// A scope closes with a block out, and its allocator gives the memory back to
// the heap. A block the heap then grows into that memory is the heap's: freed,
// it does not reach the closed allocator. Vectors grow by push, hash maps take a
// new table from the old one's allocator, and blocks grow by @resize. The blocks
// go last: behind them the heap has room elsewhere and never uses that memory
// again.
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s

import builtin::base::alloc::*
import std::io::println

eval SLAB: usize = 4096

static slab:       usize = 0
static slab_frees: i32   = 0

/// One block at the start of a slab that comes from the heap.
class Slab {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        unsafe {
            return slab as unsafe *u8
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        slab_frees += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Slab::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            var unsafe *lo = slab as unsafe *u8
            return (lo, lo + SLAB)
        }
    }
}

@allocator(Slab)
fn keep_slab() -> usize {
    return @alloc(size: 64, align: 8) as usize
}

/// A new slab, a block of it kept past its scope, and the slab given back.
fn give_back() {
    slab = System::alloc(SLAB, 16) as usize
    keep_slab()
    unsafe {
        System::free(slab as unsafe *u8, SLAB, 16)
    }
}

fn blocks() {
    var raw: [usize] = []
    for var i = 0; i < 4096; i += 1 {
        raw.push(@alloc(size: 64, align: 8) as usize)
    }

    give_back()
    unsafe {
        for var i = 0usize; i < raw.size(); i += 1 {
            var unsafe *q = @resize(size: 64, new_size: SLAB, align: 8) (raw[i] as unsafe *u8)
            raw[i] = q as usize
        }

        for var i = 0usize; i < raw.size(); i += 1 {
            @free(size: SLAB, align: 8) (raw[i] as unsafe *u8)
        }
    }
}

fn vectors() {
    var vs: [[i32]] = []
    for var i = 0; i < 512; i += 1 {
        var v: [i32] = []
        v.push(i)
        vs.push(v)
    }

    give_back()
    for var i = 0usize; i < vs.size(); i += 1 {
        while vs[i].size() < 900 {
            vs[i].push(1)
        }
    }

    vs.clear()
}

fn maps() {
    var ms: [{usize: usize}] = []
    for var i = 0usize; i < 512; i += 1 {
        var m: {usize: usize} = {}
        m[i] = i
        ms.push(m)
    }

    give_back()
    for var i = 0usize; i < ms.size(); i += 1 {
        for var k = 0usize; k < 200; k += 1 {
            ms[i][k] = k
        }
    }

    ms.clear()
}

fn main() -> i32 {
    vectors()
    println(f"vectors: {slab_frees} frees sent to the closed allocator")
    slab_frees = 0
    maps()
    println(f"maps: {slab_frees} frees sent to the closed allocator")
    slab_frees = 0
    blocks()
    println(f"blocks: {slab_frees} frees sent to the closed allocator")
    return 0
}

// CHECK: vectors: 0 frees sent to the closed allocator
// CHECK-NEXT: maps: 0 frees sent to the closed allocator
// CHECK-NEXT: blocks: 0 frees sent to the closed allocator
