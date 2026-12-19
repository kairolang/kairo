// `unsafe (p)->f` covers the whole member chain, so it is a value and not a
// place (unsafe.mdx, "unsafe as an expression"); the place is spelled
// `(unsafe (p))->f`, which assigns through the raw pointer.

struct S {
    var f: i32
}

fn main() -> i32 {
    var s = S{f: 1}
    var unsafe *p = unsafe (&s as unsafe *S)
    (unsafe (p))->f = 5
    (unsafe (p))->f += 2
    if s.f != 7 { return 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
