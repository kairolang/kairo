// Ranges of a string read while it lives, copied out of it, taken from the
// caller's string, or moved out together with it.

struct Line {
    var text: string
    var word: string
}

fn word(const s: string) -> string {
    return s[6..11]
}

fn copied(s: string) -> string {
    return s[0..5].copy()
}

fn read_here(n: i32) -> usize {
    var s = f"item number {n}"
    var t = s[5..]
    return t.size()
}

fn carried(const src: string) -> Line {
    var s = src.copy() + "!"
    var w = s[0..5]
    return Line { text: s, word: w }
}

fn put_back(const src: string) -> usize {
    var last: string = ""
    var n:    usize  = 0
    {
        var s = src.copy()
        last = s[1..]
        n    = last.size()
        last = ""
    }

    return n + last.size()
}

fn main() -> i32 {
    var s = "hello " + "world"
    var l = carried(s)
    if word(s) != "world" || copied(s.copy()) != "hello" || l.word != "hello" {
        return 1
    }

    return (read_here(7) + put_back(s) + l.text.size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 30
