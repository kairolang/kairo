// The library's own generic functions and methods, called with no generic argument
// written: std::move and copy over a string, a vector and a class, the Pattern bound
// (string, char) of contains / find / replace / count and of `in`, append, parse, push
// on a typed vector, sort_by_key with a closure, and a user generic over Eq.

class Cp { pub var v: i32  pub fn Cp(self, v: i32) { self.v = v } }

fn <T impl Eq> index_of(const v: [T;], const x: T) -> i32 {
    for i in 0..v.size() {
        if v[i] == x { return i as i32 }
    }
    return -1
}

fn main() -> i32 {
    var s = "abc"
    var t = std::move(s)
    if t.size() != 3 { return 1 }
    var u = copy(t)
    if u.size() != 3 || t.size() != 3 { return 2 }
    var v: [i32] = [1, 2, 3]
    var w = std::move(v)
    if w.size() != 3 { return 3 }
    var c = Cp(4)
    var d = copy(c)
    if d.v != 4 { return 4 }

    var h = "hello world"
    if !h.contains("wor") || !h.contains('w') || !("lo" in h) { return 5 }
    if !h.starts_with("he") || !h.ends_with('d') { return 6 }
    var i = h.find("o w")
    if i != 4 { return 7 }
    if h.replace("o", "0") != "hell0 w0rld" || h.count('l') != 3 { return 8 }

    var ap = ""
    ap.append(5)
    ap.append("x")
    ap.append(1.5)
    ap.append(true)
    if ap.size() == 0 { return 9 }
    var n = "42".parse<i32>()
    if n != 42 { return 10 }

    var iv: [i64] = []
    iv.push(1)
    iv.push(2i64)
    var sv: [string] = []
    sv.push("a")
    var b = "b"
    sv.push(b)
    if iv.size() != 2 || sv.size() != 2 { return 11 }

    var sorted: [i64] = [3, 1, 2]
    sorted.sort_by_key(fn (p: *const i64) -> i64 { return *p })
    if sorted[0] != 1 || sorted[2] != 3 { return 12 }

    var a: [i64; 3] = [5, 6, 7]
    var si: [i32] = [1, 2]
    if index_of(a, 7) != 2 || index_of(a, 9) != -1 || index_of(si, 2) != 1 { return 13 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
