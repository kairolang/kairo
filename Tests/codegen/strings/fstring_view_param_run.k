// An f-string passed to a `const string` parameter reads the same text
// and codepoint count as the string it would make: in a loop (the body's
// buffer is cleared for each), twice in one call, past the inline storage,
// with UTF-8, a converted hole, a closure body and a parameter's default.

struct Pt {
    var x: i32
    var y: i32
}

extend Pt {
    pub fn repr(const self) -> string {
        return f"({self.x}, {self.y})"
    }
}

fn same(const s: string, const want: string) -> i32 {
    if s != want || s.codepoints() != want.codepoints() {
        return 1
    }

    return 0
}

fn both(const a: string, const b: string) -> string {
    var out = a.copy()
    out.push_string(b)
    return out
}

fn dflt(const s: string = f"{6 * 7}") -> usize {
    return s.size()
}

fn main() -> i32 {
    var r = 0
    var i: i32 = 42
    r += same(f"x = {i}", "x = 42")

    for var k: i32 = 0; k < 20; ++k {
        var want = string()
        want.push_string("k")
        want.push_string(if k < 10 => "0" else => "1")
        r += same(f"k{k / 10}", want)
    }

    if both(f"{i}", f"-{i}") != "42-42" {
        r += 10
    }

    var seventy = "0123456789012345678901234567890123456789012345678901234567890123456789"
    r += same(f"{seventy}|{seventy}", "0123456789012345678901234567890123456789012345678901234567890123456789|0123456789012345678901234567890123456789012345678901234567890123456789")

    var s = "héllo"
    r += same(f"«{s}» ✓", "«héllo» ✓")

    var p = Pt{x: 3, y: -4}
    r += same(f"p = {p}", "p = (3, -4)")

    var f = fn (n: i32) -> i32 { return same(f"n={n}", "n=5") }
    r += f(5)

    if dflt() != 2 {
        r += 20
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
