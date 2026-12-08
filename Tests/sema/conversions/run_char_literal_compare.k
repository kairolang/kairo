// An untyped integer literal takes char when it is a scalar value: in a
// comparison, an initializer, an assignment, a call argument and a field.

struct Dec { var chr: char; }

fn is_quote(c: char) -> bool { return c == 0x22; }

fn main() -> i32 {
    var c: char = 'a';
    var d: char = 0x22;
    var s = Dec{chr: 0x22};
    var g: char = 0x41;
    g = 0x42;
    if c != 0x61 { return 1; }
    if d != 0x22 { return 2; }
    if !(s.chr == 0x22) { return 3; }
    if !is_quote(0x22) { return 4; }
    if g != 'B' { return 5; }
    if is_quote('a') { return 6; }
    return 0;
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
