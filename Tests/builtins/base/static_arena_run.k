// StaticHeap, called directly: every power-of-two alignment up to 4096 is
// honoured, a freed block is handed out again whatever its age, a resize
// grows in place when the block after it is free and is refused when it is
// used, realloc keeps the bytes, alloc_zeroed zeroes a reused block, and
// exhaustion returns null with the heap still usable.

import std::io

fn addr(p: unsafe *u8) -> usize = p as usize

fn main() -> i32 {
    var bad = 0

    // A fresh heap cuts `first`, x and y in address order from its one free
    // block, so what follows y is free. The resize checks rely on that, so
    // they run before the aligned requests leave free gaps between blocks.
    var unsafe *first = StaticHeap::alloc(1, 1)

    // A freed block is handed out again, the older one and the newest alike.
    var unsafe *x = StaticHeap::alloc(64, 8)
    var unsafe *y = StaticHeap::alloc(64, 8)
    StaticHeap::free(x, 64, 8)
    var unsafe *z = StaticHeap::alloc(64, 8)
    if addr(z) != addr(x) {
        io::println("free of an older block was not reused")
        bad += 1
    }

    StaticHeap::free(z, 64, 8)
    var unsafe *z2 = StaticHeap::alloc(64, 8)
    if addr(z2) != addr(z) {
        io::println("free of the last block was not reused")
        bad += 1
    }

    // Resize: refused when the block after is used (y follows z2), in place
    // when it is free (the rest of the heap follows y).
    if StaticHeap::resize(z2, 64, 256, 8) {
        io::println("grow into a used block accepted")
        bad += 1
    }

    if !StaticHeap::resize(y, 64, 128, 8) {
        io::println("grow into free space refused")
        bad += 1
    }

    if !StaticHeap::resize(y, 128, 32, 8) {
        io::println("shrink refused")
        bad += 1
    }

    // Realloc with free space after the block grows it in place and keeps
    // its bytes.
    unsafe {
        for var i: usize = 0; i < 32; i++ {
            y[i] = (i * 3) as u8
        }
    }

    var unsafe *y2 = StaticHeap::realloc(y, 32, 100, 8)
    if addr(y2) != addr(y) {
        io::println("realloc moved a block with free space after it")
        bad += 1
    } else {
        unsafe {
            for var i: usize = 0; i < 32; i++ {
                if y2[i] != (i * 3) as u8 {
                    bad += 1
                }
            }
        }
    }

    // Alignment. The space an aligned block skips is free and serves a later
    // request, so blocks are not handed out in address order.
    for var a: usize = 1; a <= 4096; a = a * 2 {
        var unsafe *p = StaticHeap::alloc(3, a)
        if p == &null || addr(p) % a != 0 || addr(p) == addr(first) {
            io::println(f"align {a}: bad block")
            bad += 1
        }
    }

    // A reused block holds old bytes; alloc_zeroed clears them.
    var unsafe *w = StaticHeap::alloc(16, 8)
    unsafe {
        for var i: usize = 0; i < 16; i++ {
            w[i] = 0xAB
        }
    }

    StaticHeap::free(w, 16, 8)
    var unsafe *w2 = StaticHeap::alloc_zeroed(16, 8)
    unsafe {
        for var i: usize = 0; i < 16; i++ {
            if w2[i] != 0 {
                io::println("alloc_zeroed left a byte")
                bad += 1
                break
            }
        }
    }

    // Exhaustion is null and leaves the heap usable.
    if StaticHeap::alloc(1000000, 8) != &null {
        io::println("an oversized request succeeded")
        bad += 1
    }

    var n = 0
    while StaticHeap::alloc(1024, 8) != &null {
        n += 1
    }

    if n == 0 || n > 64 {
        io::println(f"filled with {n} blocks")
        bad += 1
    }

    if StaticHeap::alloc(1024, 8) != &null || StaticHeap::realloc(w2, 16, 4096, 8) != &null {
        io::println("a full heap handed out a block")
        bad += 1
    }

    StaticHeap::free(w2, 16, 8)
    if StaticHeap::alloc(16, 8) == &null {
        io::println("a freed block of a full heap was not handed out")
        bad += 1
    }

    io::println(if bad == 0 => "ok" else => "FAILED")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: ok
