// A narrowed nullable move-only local (`var f? = string::from_utf8(b)` inside
// `if f?`) is returned by name from a function that returns the plain type, and
// is moved, not copied: the nullables page says a known non-null nullable is
// used as its `T` directly.
// The case is the helper of a Rust from_utf8-style round trip.
//

fn from_bytes(const b: [const u8;]) -> string {
    var f? = string::from_utf8(b)
    if f? {
        return f
    }

    return string()
}

fn main() -> i32 {
    var s = from_bytes(b"h\xc3\xa9llo")
    if !(s == "héllo") {
        return 1
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
