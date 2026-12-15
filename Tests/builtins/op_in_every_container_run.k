// `x in c`, the containment form of `op in`, on every builtin container:
// vector, map (by key), set, fixed array and a const one, slices mutable and
// const, a subslice, string (substring and char) and a range, with string,
// float, char, byte, vector and Eq class elements.

class P {
    pub var x: i32

    pub fn P(self, x: i32) {
        self.x = x
    }

    pub fn op == (const self, const o: P) -> bool {
        return self.x == o.x
    }
}

extend P impl Eq { }

fn in_slice(s: [i32;]) -> bool {
    return 2 in s
}

fn in_const_slice(s: [const i32;]) -> bool {
    return 9 in s
}

fn in_string_slice(s: [string;]) -> bool {
    return "b" in s
}

fn in_const_vector(const v: [i32]) -> bool {
    return 2 in v
}

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    if !(2 in v) || 5 in v || !in_const_vector(v) {
        return 10
    }

    var m: {i32: i32} = {1: 2}
    if !(1 in m) || 2 in m {
        return 11
    }

    var s: {i32} = {1, 2}
    if !(1 in s) || 3 in s {
        return 12
    }

    var   a:  [i32; 3] = [1, 2, 3]
    const ca: [i32; 3] = [1, 2, 3]
    if !(2 in a) || !(3 in ca) || 4 in ca {
        return 13
    }

    if !in_slice(a) || in_const_slice(a) {
        return 14
    }

    if !(2 in a[0..2]) || 3 in a[0..2] {
        return 15
    }

    var str: string = "hello"
    if !("ell" in str) || !('e' in str) || "elx" in str || 'z' in str {
        return 16
    }

    var vs: [string]        = ["a", "b"]
    var ss: {string}        = {"a"}
    var ms: {string: [i32]} = {"a": [1]}
    if !("a" in vs) || !in_string_slice(vs) || !("a" in ss) || !("a" in ms) || "c" in ms {
        return 17
    }

    var vf: [f64]  = [1.5, 2.5]
    var vc: [char] = ['a']
    var vb: [u8]   = [1, 2]
    var b:  u8     = 2
    if !(2.5 in vf) || !('a' in vc) || !(b in vb) {
        return 18
    }

    var vp: [P] = [P(1), P(2)]
    if !(P(2) in vp) || P(3) in vp {
        return 19
    }

    var vv: [[i32]] = [[1], [2]]
    var w:  [i32]   = [2]
    var sv: {[i32]} = {[1]}
    if !(w in vv) || w in sv {
        return 20
    }

    var x = 5
    if !(x in (0..10)) || !(x in (0..=5)) || x in (0..5) {
        return 21
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
