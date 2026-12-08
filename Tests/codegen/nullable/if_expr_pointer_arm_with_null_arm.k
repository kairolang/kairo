// An if expression with a non-null pointer arm and a `&null` arm takes the
// declared nullable pointer type, plain and inside a generic function.

fn pick(c: bool, y: *i32) -> i32 {
    var x: *i32? = if (c) => (y) else => &null
    if (x != &null) { return 1 }
    return 0
}

fn <T> pick_gen(c: bool, y: *T) -> bool {
    var x: *T? = if (c) => (y) else => &null
    return x != &null
}

fn main() -> i32 {
    var v: i32 = 5
    if (!pick_gen(true, &v) || pick_gen(false, &v)) { return 7 }
    return pick(true, &v) * 10 + pick(false, &v) - 10
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
