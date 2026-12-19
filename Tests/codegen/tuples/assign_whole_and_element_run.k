// A tuple variable is assigned whole (`t = f()`) or by element (`t.0 = v`),
// and a destructuring declaration reads it back into names. A tuple literal of
// existing variables on the left of `=` is not a place, so a swap goes
// through a tuple variable.

fn pair() -> (i32, i32) { return (1, 2); }

fn <T> twin(const a: T, const b: T) -> (T, T) { return (a, b); }

fn main() -> i32 {
    var t = (0, 0);
    t = pair();
    if t.0 != 1 || t.1 != 2 { return 1; }

    t.0 = 7;
    if t.0 != 7 || t.1 != 2 { return 2; }

    var a: i32 = 10;
    var b: i32 = 20;
    var swap = (b, a);
    t = swap;
    var (x, y) = t;
    if x != 20 || y != 10 { return 3; }

    var g = (0u8, 0u8);
    g = twin(3u8, 4u8);
    if g.0 != 3u8 || g.1 != 4u8 { return 4; }
    return 0;
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
