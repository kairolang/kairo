// An instance of a generic record is zero-sized when its fields are, in every
// argument: `sizeof` of it in a `requires` clause is 0 there, so the partial
// is chosen for `Box<Guard>` and for a box of that box.

struct Guard { }
struct <T> Box { var v: T }

struct <T> Pick { var tag: u8 }
struct <T> Pick<T> requires sizeof T == 0 { var tag: u8; var extra: u8 }

fn main() -> i32 {
    if sizeof Pick<Box<Guard>> != 2 { return 1 }
    if sizeof Pick<Box<Box<Guard>>> != 2 { return 2 }
    var p = Pick<Box<Guard>> { tag: 4, extra: 5 }
    if p.tag != 4 || p.extra != 5 { return 3 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
