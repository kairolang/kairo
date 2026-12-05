// From -O2 strip-mine (Optimize/StripMine.k) unrolls a loop that indexes
// a small local array with i % N by N, with a remainder loop for the last
// n % N iterations, and replaces each unrolled copy's remainder with its
// constant lane. In the tree checked below the unrolled loop keeps no
// remainder (the remainder loop keeps its own, `.epil`), its trip count is
// n rounded down to a multiple of N, and in lanes8 the lanes live in
// registers across the loop (LICM's `.promoted` loads). -fno-vectorize
// keeps SLP from rewriting the lanes into vectors, so the names stay put.
//
// lanes8 is the hash loop the pass exists for; lanes3 has a divisor that is
// not a power of two; mask4 writes the lane as i & 3; signed4 counts with
// an i64; from3 starts at 3, so its lanes are rotated.
//
// Left alone: skip_written steps i twice in some iterations, so i % 8
// takes no fixed lane per copy; skip_start starts at a parameter, so the
// unrolled loop would not start at a known lane; skip_big indexes 256
// bytes, more than registers can hold. --disable-kairo-pass=strip-mine
// leaves lanes8 as LLVM alone shapes it (unrolled by 2, a remainder kept).
// The pass runs from -O2, where the backend unrolls loops, and not with
// -fno-unroll-loops or under -Os.

fn step(h: u32, b: u8) -> u32 {
    var x = (h << 5) + h + (b as u32)
    return (x + (x << 10)) ^ (x >> 6)
}

@no_inline
fn lanes8(const data: [u8]) -> u32 {
    var hashes: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 8
        hashes[idx] = step(hashes[idx], data[i])
    }

    return hashes[0] ^ hashes[3] ^ hashes[7]
}

@no_inline
fn lanes3(const data: [u8]) -> u32 {
    var lanes: [u32; 3] = [1, 2, 3]
    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 3
        lanes[idx] = step(lanes[idx], data[i])
    }

    return lanes[0] ^ lanes[1] ^ lanes[2]
}

@no_inline
fn mask4(const data: [u8]) -> u32 {
    var lanes: [u32; 4] = [1, 2, 3, 4]
    for var i: usize = 0; i < data.size(); i += 1 {
        lanes[i & 3] = step(lanes[i & 3], data[i])
    }

    return lanes[0] ^ lanes[1] ^ lanes[2] ^ lanes[3]
}

@no_inline
fn signed4(const data: [u8]) -> u32 {
    var lanes: [u32; 4] = [1, 2, 3, 4]
    var m               = data.size() as i64
    for var i: i64 = 0; i < m; i += 1 {
        var idx = (i % 4) as usize
        lanes[idx] = step(lanes[idx], data[i as usize])
    }

    return lanes[0] ^ lanes[1] ^ lanes[2] ^ lanes[3]
}

@no_inline
fn from3(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = 3; i < data.size(); i += 1 {
        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i])
    }

    return lanes[0] ^ lanes[3] ^ lanes[7]
}

@no_inline
fn skip_written(const data: [u8]) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i])
        if data[i] == 0 {
            i += 1
        }
    }

    return lanes[0] ^ lanes[3] ^ lanes[7]
}

@no_inline
fn skip_start(const data: [u8], k: usize) -> u32 {
    var lanes: [u32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    for var i: usize = k; i < data.size(); i += 1 {
        var idx = i % 8
        lanes[idx] = step(lanes[idx], data[i])
    }

    return lanes[0] ^ lanes[3] ^ lanes[7]
}

@no_inline
fn skip_big(const data: [u8]) -> u32 {
    var big: [u32; 64]
    for var k: usize = 0; k < 64; k += 1 {
        big[k] = k as u32
    }

    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 8
        big[idx] = step(big[idx], data[i])
    }

    return big[0] ^ big[3] ^ big[7]
}

fn main() -> i32 {
    var d = [u8]::filled(100, 3)
    var s = lanes8(d) ^ lanes3(d) ^ mask4(d) ^ signed4(d) ^ from3(d)
    s ^= skip_written(d) ^ skip_start(d, 2) ^ skip_big(d)
    return (s % 7) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.on %t.off %t.vec
// RUN: %kairo %s --emit=llvm-ir -O2 -fno-vectorize --target=x86_64-linux-gnu --cache-dir %t.on
// RUN: %kairo %s --emit=llvm-ir -O2 -fno-vectorize --target=x86_64-linux-gnu --cache-dir %t.off --disable-kairo-pass=strip-mine
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.vec
// RUN: %FileCheck %s --check-prefix=ON < %t.on/strip_mine_ir.ll
// RUN: %FileCheck %s --check-prefix=NOREM < %t.on/strip_mine_ir.ll
// RUN: %FileCheck %s --check-prefix=OFF < %t.off/strip_mine_ir.ll
// RUN: %FileCheck %s --check-prefix=VEC < %t.vec/strip_mine_ir.ll
// RUN: %kairo --print-kairo-passes -O2 | %FileCheck %s --check-prefix=LIST
// RUN: %kairo --print-kairo-passes -Os | %FileCheck %s --check-prefix=LIST0
// RUN: %kairo --print-kairo-passes -O0 | %FileCheck %s --check-prefix=LIST0
// RUN: %kairo --print-kairo-passes -O1 | %FileCheck %s --check-prefix=LIST0
// RUN: %kairo --print-kairo-passes -O2 -fno-unroll-loops | %FileCheck %s --check-prefix=LIST0

// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir6lanes8E
// ON-DAG:   %unroll_iter = and i64 %{{[^,]+}}, -8{{$}}
// ON-DAG:   %rem.epil = and i64 %{{[^,]+}}, 7{{$}}
// ON-DAG:   .promoted = load i32
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir6lanes3E
// ON-DAG:   %unroll_iter =
// ON-DAG:   %rem.epil = urem i64 %{{[^,]+}}, 3{{$}}
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir5mask4E
// ON-DAG:   %unroll_iter = and i64 %{{[^,]+}}, -4{{$}}
// ON-DAG:   %and.epil = and i64 %{{[^,]+}}, 3{{$}}
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir7signed4E
// ON-DAG:   %unroll_iter = and i64 %{{[^,]+}}, {{-4|9223372036854775804}}{{$}}
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir5from3E
// ON-DAG:   %unroll_iter = and i64 %{{[^,]+}}, -8{{$}}
// ON-DAG:   %rem.epil = and i64 %{{[^,]+}}, 7{{$}}
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir12skip_writtenE
// ON-NOT:   %unroll_iter
// ON:       %rem = and i64 %{{[^,]+}}, 7{{$}}
// ON-NOT:   %unroll_iter
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir10skip_startE
// ON-NOT:   , -8{{$}}
// ON:       %rem = and i64
// ON-NOT:   , -8{{$}}
// ON:       {{^}}}
// ON-LABEL: define {{.*}}@_ZN13strip_mine_ir8skip_bigE
// ON-NOT:   , -8{{$}}
// ON:       %rem = and i64
// ON-NOT:   , -8{{$}}
// ON:       {{^}}}

// The unrolled loops keep no remainder of their own.
// NOREM-LABEL: define {{.*}}@_ZN13strip_mine_ir6lanes8E
// NOREM-NOT:   %rem{{(\.[0-9]+)?}} =
// NOREM:       {{^}}}
// NOREM-LABEL: define {{.*}}@_ZN13strip_mine_ir6lanes3E
// NOREM-NOT:   %rem{{(\.[0-9]+)?}} =
// NOREM:       {{^}}}
// NOREM-LABEL: define {{.*}}@_ZN13strip_mine_ir5mask4E
// NOREM-NOT:   %and{{(\.[0-9]+)?}} =
// NOREM:       {{^}}}
// NOREM-LABEL: define {{.*}}@_ZN13strip_mine_ir7signed4E
// NOREM-NOT:   %rem{{(\.urem)?(\.[0-9]+)?}} =
// NOREM:       {{^}}}
// NOREM-LABEL: define {{.*}}@_ZN13strip_mine_ir5from3E
// NOREM-NOT:   %rem{{(\.[0-9]+)?}} =
// NOREM:       {{^}}}

// OFF-LABEL: define {{.*}}@_ZN13strip_mine_ir6lanes8E
// OFF-NOT:   , -8{{$}}
// OFF:       %rem = and i64
// OFF-NOT:   , -8{{$}}
// OFF:       {{^}}}

// With the vectorizers on, the loop vectorizer and SLP may rewrite the
// lanes into vectors; the unrolled loop still keeps no remainder.
// VEC-LABEL: define {{.*}}@_ZN13strip_mine_ir6lanes8E
// VEC-NOT:   %rem{{(\.[0-9]+)?}} =
// VEC:       {{^}}}

// LIST:  strip-mine       vectorizer-start         on
// LIST0: strip-mine       vectorizer-start         off
