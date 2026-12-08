// StaticHeap under a fixed pseudo-random sequence of alloc, free, resize and
// realloc over mixed sizes and alignments, on the default 64 KiB buffer.
// Every live block carries a pattern of its own, so a block that overlaps
// another, moves without its bytes or loses its alignment is seen; the
// heap's own check runs throughout; and once everything is freed the buffer
// is one free block again, shown by one allocation that takes all of it.
//
// With -DSPLIT the same 64 KiB is four pools: a 16 KiB static buffer and
// three regions that touch each other. A block never spans two pools, so
// at the end each pool is one free block of its own.

import std::io

eval SLOTS: usize = 96

eval if defined!(SPLIT) {
    eval              POOLS:      usize       = 4
    eval              POOL_BYTES: usize       = 16384
    @align(16) static extra:      [u8; 49152]
} else {
    eval POOLS:      usize = 1
    eval POOL_BYTES: usize = 65536
}

fn fill(p: unsafe *u8, n: usize, tag: usize) {
    unsafe {
        for var i: usize = 0; i < n; i++ {
            p[i] = ((tag + i) & 0xff) as u8
        }
    }
}

fn holds(p: unsafe *u8, n: usize, tag: usize) -> bool {
    unsafe {
        for var i: usize = 0; i < n; i++ {
            if p[i] != ((tag + i) & 0xff) as u8 {
                return false
            }
        }
    }

    return true
}

// xorshift64: the same sequence on every run and every target.
fn step(s: u64) -> u64 {
    var x = s
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    return x
}

// Sizes from a few bytes to several KiB, small ones most often.
fn pick_size(r: u64) -> usize {
    var k = ((r >> 8) % 16) as usize
    var v = ((r >> 16) % 4096) as usize
    if k < 9 {
        return 1 + v % 96
    }

    if k < 14 {
        return 97 + v % 900
    }

    return 1000 + v * 2
}

fn main() -> i32 {
    var bad                = 0
    var ptr:   [usize; 96]
    var size:  [usize; 96]
    var align: [usize; 96]
    var s:     u64         = 0x9E3779B97F4A7C15u64
    var made               = 0
    var moved              = 0
    var grown              = 0
    var full               = 0

    eval if defined!(SPLIT) {
        var unsafe *e = unsafe &extra[0]
        if !StaticHeap::add_region(e, 16384)
            || !StaticHeap::add_region(e + 32768, 16384)
            || !StaticHeap::add_region(e + 16384, 16384) {
            io::println("add_region refused a region")
            bad += 1
        }
    }

    for var it = 0; it < 40000; it++ {
        s = step(s)
        var i = (s % (SLOTS as u64)) as usize
        var r = s >> 20
        unsafe {
            var unsafe *p = ptr[i] as unsafe *u8
            if ptr[i] == 0 {
                var a: usize = 1usize << ((r % 8) as usize)
                if r % 97 == 0 {
                    a = 4096
                }

                var        n  = pick_size(r)
                var unsafe *q = StaticHeap::alloc(n, a)
                if q == &null {
                    full += 1
                } else {
                    if (q as usize) % a != 0 {
                        io::println(f"alloc({n}, {a}): misaligned")
                        bad += 1
                    }

                    fill(q, n, i * 7 + n)
                    ptr[i]   = q as usize
                    size[i]  = n
                    align[i] = a
                    made += 1
                }
            } else if !holds(p, size[i], i * 7 + size[i]) {
                io::println(f"slot {i}: bytes changed under a live block")
                bad += 1
                ptr[i] = 0
            } else if r % 3 == 0 {
                StaticHeap::free(p, size[i], align[i])
                ptr[i] = 0
            } else if r % 3 == 1 {
                var        n    = pick_size(r)
                var        keep = if n < size[i] => n else => size[i]
                var unsafe *q   = StaticHeap::realloc(p, size[i], n, align[i])
                if q == &null {
                    full += 1
                } else {
                    if (q as usize) % align[i] != 0 || !holds(q, keep, i * 7 + size[i]) {
                        io::println(
                            f"realloc({size[i]} -> {n}): bytes or alignment lost",
                        )

                        bad += 1
                    }

                    if q != p {
                        moved += 1
                    }

                    fill(q, n, i * 7 + n)
                    ptr[i]  = q as usize
                    size[i] = n
                }
            } else {
                var n    = pick_size(r)
                var keep = if n < size[i] => n else => size[i]
                if StaticHeap::resize(p, size[i], n, align[i]) {
                    if !holds(p, keep, i * 7 + size[i]) {
                        io::println(f"resize({size[i]} -> {n}): bytes lost")
                        bad += 1
                    }

                    if n > size[i] {
                        grown += 1
                    }

                    fill(p, n, i * 7 + n)
                    size[i] = n
                } else if n <= size[i] {
                    io::println(
                        f"resize({size[i]} -> {n}): a shrink was refused",
                    )

                    bad += 1
                }
            }
        }

        if it % 256 == 0 && !StaticHeap::check() {
            io::println(f"step {it}: the heap is inconsistent")
            bad += 1
            break
        }
    }

    // The sequence has to reach every path, or the checks above prove little.
    if made < 5000 || moved < 500 || grown < 100 || full == 0 {
        io::println(
            f"weak run: {made} made, {moved} moved, {grown} grown in place, {full} refused",
        )

        bad += 1
    }

    var live: usize = 0
    for var i: usize = 0; i < SLOTS; i++ {
        if ptr[i] != 0 {
            live += 1
        }
    }

    if StaticHeap::live_blocks() != live {
        io::println(f"{StaticHeap::live_blocks()} live blocks, {live} expected")
        bad += 1
    }

    unsafe {
        for var i: usize = 0; i < SLOTS; i++ {
            if ptr[i] != 0 {
                var unsafe *p = ptr[i] as unsafe *u8
                if !holds(p, size[i], i * 7 + size[i]) {
                    io::println(f"slot {i}: bytes changed by the end")
                    bad += 1
                }

                StaticHeap::free(p, size[i], align[i])
            }
        }
    }

    if StaticHeap::live_blocks() != 0 || !StaticHeap::check() {
        io::println("blocks left after freeing everything")
        bad += 1
    }

    // Each pool is one free block again: all of it but its six words of
    // headers fits in one allocation, once per pool.
    var whole            = POOL_BYTES - 6 * sizeof usize
    var got:  [usize; 4]
    for var k: usize = 0; k < POOLS; k++ {
        got[k] = StaticHeap::alloc(whole, 8) as usize
        if got[k] == 0 {
            io::println(f"pool {k}: the freed heap is not one block per pool")
            bad += 1
        }
    }

    unsafe {
        for var k: usize = 0; k < POOLS; k++ {
            if got[k] != 0 {
                StaticHeap::free(got[k] as unsafe *u8, whole, 8)
            }
        }
    }

    io::println(if bad == 0 => "ok" else => "FAILED")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.d2 && rm -f %t.exe %t.o2.exe %t.split.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: ok
// CHECK-NOT: FAILED
// RUN: %kairo %s -DSPLIT -DKAIRO_STATIC_HEAP=16384 -O2 -o %t.split.exe --cache-dir %t.d2
// RUN: %t.split.exe | %FileCheck %s
