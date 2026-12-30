// `typeof T == usize` in a generic function is false at `u64`, also where the
// target has one type for the two. macOS has two, so nothing can fail there
// XFAIL: !host-darwin

fn <T> pick(x: T) -> i32 {
    eval if typeof T == usize {
        return 2
    } else {
        return 1
    }
}

fn main() -> i32 {
    var a: usize = 1
    var b: u64   = 1
    return if (pick(a) * 10 + pick(b) == 21) => (0) else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|warning}}
// RUN: %t.exe
