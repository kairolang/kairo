// From -O2 strip-mine (Optimize/StripMine.k) unrolls a loop that indexes
// a small local array with i % N by N and replaces each copy's remainder
// with its lane. Each function here hashes n bytes into N lanes with the
// remainder; its _ref twin does the same with a lane counter the pass does
// not match. For every n the two agree, at -O0 and at -O2, and the totals
// are the values the compiler produced before the pass existed. The sizes
// are 0, 1, N - 1, N, N + 1, 2N + 3 and 1000, so the remainder loop runs
// from 0 to N - 1 times and the unrolled loop from 0 to 1000 / N.
//
// The shapes: an unsigned index (mod8, mod3), a mask (mask4), a signed
// 64-bit index (signed4), a signed 32-bit index widened for the subscript
// (signed5), a body that also uses i (uses_i), a loop that breaks out
// early (brk), and a start of 3, not a multiple of N (from3).

import std::io

fn step(h: u32, b: u8) -> u32 {
    var x = (h << 5) + h + (b as u32)
    return (x + (x << 10)) ^ (x >> 6)
}

@no_inline
fn mod8(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i])
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn mod8_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    var lane: usize     = 0
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[lane] = step(lanes[lane], data[i])
        lane += 1
        if lane == 8 {
            lane = 0
        }
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn mod3(const data: [u8]) -> u32 {
    var lanes: [u32; 3] = [1, 2, 3]
    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 3
        lanes[idx] = step(lanes[idx], data[i])
    }

    return (lanes[0] * 31 + lanes[1]) * 31 + lanes[2]
}

@no_inline
fn mod3_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 3] = [1, 2, 3]
    var lane: usize     = 0
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[lane] = step(lanes[lane], data[i])
        lane += 1
        if lane == 3 {
            lane = 0
        }
    }

    return (lanes[0] * 31 + lanes[1]) * 31 + lanes[2]
}

@no_inline
fn mask4(const data: [u8]) -> u32 {
    var lanes: [u32; 4] = [1, 2, 3, 4]
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[i & 3] = step(lanes[i & 3], data[i])
    }

    return ((lanes[0] * 31 + lanes[1]) * 31 + lanes[2]) * 31 + lanes[3]
}

@no_inline
fn mask4_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 4] = [1, 2, 3, 4]
    var lane: usize     = 0
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[lane] = step(lanes[lane], data[i])
        lane += 1
        if lane == 4 {
            lane = 0
        }
    }

    return ((lanes[0] * 31 + lanes[1]) * 31 + lanes[2]) * 31 + lanes[3]
}

@no_inline
fn signed4(const data: [u8]) -> u32 {
    var lanes: [u32; 4] = [1, 2, 3, 4]
    var m               = data.size() as i64
    for var i: i64 = 0; i < m; i += 1 {
        var idx = (i % 4) as usize
        lanes[idx] = step(lanes[idx], data[i as usize])
    }

    return ((lanes[0] * 31 + lanes[1]) * 31 + lanes[2]) * 31 + lanes[3]
}

@no_inline
fn signed5(const data: [u8]) -> u32 {
    var lanes: [u32; 5] = [1, 2, 3, 4, 5]
    var m               = data.size() as i32
    for var i: i32 = 0; i < m; i += 1 {
        var idx = (i % 5) as usize
        lanes[idx] = step(lanes[idx], data[i as usize])
    }

    var s: u32 = 0
    for var k: usize = 0; k < 5; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn signed5_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 5] = [1, 2, 3, 4, 5]
    var lane: usize     = 0
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[lane] = step(lanes[lane], data[i])
        lane += 1
        if lane == 5 {
            lane = 0
        }
    }

    var s: u32 = 0
    for var k: usize = 0; k < 5; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn uses_i(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i]) + (i as u32) * 3
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn uses_i_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    var lane: usize     = 0
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[lane] = step(lanes[lane], data[i]) + (i as u32) * 3
        lane += 1
        if lane == 8 {
            lane = 0
        }
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn brk(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = 0; i < data.size(); i += 1 {
        if data[i] == 255 {
            break
        }

        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i])
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn brk_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    var lane: usize     = 0
    for var i: usize = 0; i < data.size(); i += 1 {
        if data[i] == 255 {
            break
        }

        lanes[lane] = step(lanes[lane], data[i])
        lane += 1
        if lane == 8 {
            lane = 0
        }
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn from3(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = 3; i < data.size(); i += 1 {
        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i])
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

@no_inline
fn from3_ref(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    var lane: usize     = 3
    for var i: usize = 3; i < data.size(); i += 1 {
        lanes[lane] = step(lanes[lane], data[i])
        lane += 1
        if lane == 8 {
            lane = 0
        }
    }

    var s: u32 = 0
    for var k: usize = 0; k < 8; k += 1 {
        s = s * 31 + lanes[k]
    }

    return s
}

/// The first `n` bytes of `data`, so a loop bounded by its size needs no
/// bounds check, as the strip-mined loops must.
fn prefix(const data: [u8], n: usize) -> [u8] {
    var out = [u8]::filled(n, 0)
    for var i: usize = 0; i < n; i += 1 {
        out[i] = data[i]
    }

    return out
}

/// The sizes for N lanes; 1000 last.
fn sizes(lanes: usize) -> [usize] {
    return [0, 1, lanes - 1, lanes, lanes + 1, 2 * lanes + 3, 1000]
}

fn main() -> i32 {
    // 255 first appears at index 228, where brk stops.
    var data = [u8]::filled(1000, 0)
    for var i: usize = 0; i < 1000; i += 1 {
        data[i] = ((i * 37 + 11) % 256) as u8
    }

    var total: u32 = 0
    var bad        = 0
    for n in sizes(8) {
        var bytes = prefix(data, n)
        var a     = mod8(bytes)
        var b     = mod8_ref(bytes)
        var c     = uses_i(bytes)
        var d     = uses_i_ref(bytes)
        var e     = brk(bytes)
        var f     = brk_ref(bytes)
        var g     = from3(bytes)
        var h     = from3_ref(bytes)
        if a != b || c != d || e != f || g != h {
            io::println(f"lanes of 8 differ at n = {n}: {a} {b} {c} {d} {e} {f} {g} {h}")
            bad += 1
        }

        total = total * 31 + a + c + e + g
    }

    for n in sizes(3) {
        var bytes = prefix(data, n)
        var a     = mod3(bytes)
        var b     = mod3_ref(bytes)
        if a != b {
            io::println(f"lanes of 3 differ at n = {n}: {a} {b}")
            bad += 1
        }

        total = total * 31 + a
    }

    for n in sizes(4) {
        var bytes = prefix(data, n)
        var a     = mask4(bytes)
        var b     = mask4_ref(bytes)
        var c     = signed4(bytes)
        if a != b || c != b {
            io::println(f"lanes of 4 differ at n = {n}: {a} {b} {c}")
            bad += 1
        }

        total = total * 31 + a
    }

    for n in sizes(5) {
        var bytes = prefix(data, n)
        var a     = signed5(bytes)
        var b     = signed5_ref(bytes)
        if a != b {
            io::println(f"lanes of 5 differ at n = {n}: {a} {b}")
            bad += 1
        }

        total = total * 31 + a
    }

    io::println(f"differences: {bad}")
    io::println(f"total: {total}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O2 -o %t.d/o2.exe --cache-dir %t.d/c2
// RUN: %kairo %s -O0 -o %t.d/o0.exe --cache-dir %t.d/c0
// RUN: %t.d/o2.exe | %FileCheck %s
// RUN: %t.d/o0.exe | %FileCheck %s
// CHECK-NOT: differ
// CHECK:     differences: 0
// CHECK:     total: 525621333
