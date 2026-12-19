// XFAIL: *
// A generator may yield `void`: each `yield` is one step and the consumer
// sees one unit item per step. Waits on `void` as the promise type of the
// builtin generator machinery.

fn steps() -> yield void {
    yield ()
    yield ()
    yield ()
}

fn main() -> i32 {
    var n = 0
    for var x in steps() { n += 1 }
    if n != 3 { return 1 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
