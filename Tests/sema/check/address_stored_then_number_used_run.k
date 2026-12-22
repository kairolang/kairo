// An address of a local kept in a static is accepted when it is put back
// before the block ends: by a store to the static after the local was
// written, or by a function the local's address is handed to.

static g: *i32? = &null

fn drop_it(p: *i32) {
    if g == p {
        g = &null
    }
}

fn reset() -> i32 {
    var n = 5
    g = &n
    n += 1
    g = &null
    return n
}

fn handed_back() -> i32 {
    var n = 7
    g = &n
    n += 1
    drop_it(&n)
    return n
}

fn main() -> i32 {
    var r = reset() + handed_back()
    return if (g == &null) => (r) else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 14
