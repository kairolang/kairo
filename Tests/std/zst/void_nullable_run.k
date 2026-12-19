// XFAIL: *
// A nullable `void` holds its presence only: null, a unit value and a call
// that returns `void` all convert to it, and it works as a return type.
// Waits on `void?` having a storage form and the conversion from a call
// that returns `void`.

fn nothing() { }

fn make(b: bool) -> void? {
    if b {
        return nothing()
    }

    return null
}

fn main() -> i32 {
    var x: void? = null
    if x? { return 1 }
    x = ()
    if !x? { return 2 }
    if !make(true)? { return 3 }
    if make(false)? { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
