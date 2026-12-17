// A void? holds a flag and no payload: null and non-null tell apart, in a
// local, a field and a generic.

struct <T> Box { var v: T?; var k: u8 }

fn make(on: bool) -> void? {
    var r: void? = null
    if on {
        r = ()
    }
    return r
}

fn main() -> i32 {
    var a: void? = null
    var b: void? = ()
    if a != null || b == null { return 1 }
    if make(true) == null || make(false) != null { return 2 }

    var x = Box<void> { v: (), k: 4 }
    var y = Box<void> { v: null, k: 5 }
    if x.v == null || y.v != null || x.k != 4 || y.k != 5 { return 3 }
    if sizeof void? != 1 { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
