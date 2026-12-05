// A range literal beside a forwarded pack, in a call the instance resolves,
// takes the range its parameter asks for when every candidate has one
// parameter at its place: `width(args..., 0..3)` at `r: Range<usize>` is a
// `Range<usize>`, as at a call resolved in place. After every expansion the
// argument counts from the back, before every expansion from the front.

fn width(a: i32, r: Range<usize>) -> usize {
    return r.end - r.begin
}

fn head(r: Range<u8>, a: i32) -> u8 {
    return r.end - r.begin
}

fn <...T> tail_fwd(...args: T) -> usize {
    return width(args..., 0..3)
}

fn <...T> head_fwd(...args: T) -> u8 {
    return head(1..5, args...)
}

fn main() -> i32 {
    if tail_fwd(1) != 3 {
        return 1
    }

    if head_fwd(1) != 4 {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
