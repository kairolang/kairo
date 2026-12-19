// Addresses of locals assigned and then read or put back before their block
// ends: to a local of the same block, to a static reset before the block
// ends, and to an outer local read and reset in the inner block.

static g: *i32? = &null

fn same_block() -> i32 {
    var a  = 1
    var b  = 2
    var *p = &a
    p = &b
    return *p
}

fn reset() -> i32 {
    var n = 5
    g = &n
    var r = n + 1
    g = &null
    return r
}

fn read_inside() -> i32 {
    var a   = 0
    var *p  = &a
    var out = 0
    {
        var n = 7
        p   = &n
        out = *p
        p   = &a
    }

    return out
}

fn main() -> i32 {
    return same_block() + reset() + read_inside()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 15
