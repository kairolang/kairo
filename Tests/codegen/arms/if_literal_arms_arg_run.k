// An `if` with untyped integer literal arms passed to a `u16` parameter
// takes the parameter's type, and each arm's value reaches the callee.

fn take(m: u16) -> u16 = m

fn pick(ro: bool) -> u16 = take(if (ro) => 0o444 else => 0o666)

fn main() -> i32 {
    if pick(true) != 292 || pick(false) != 438 {
        return 1
    }

    var n = 5
    if take(if (n > 3) => 1 else if (n > 1) => 2 else => 3 + 4) != 1 {
        return 2
    }

    return 42
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
