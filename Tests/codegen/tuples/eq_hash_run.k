// The compiler supplies a tuple's ==, != and its Eq and Hash conformance,
// element-wise, for every size: == and != on tuples of 2, 17 and 128
// elements, x in a vector, a set and a map keyed by tuples, nested tuples, a
// record and a string as elements, and equal tuples hashing equal.

struct P {
    var a: i32 = 0
    var b: i32 = 0

    fn op == (const self, const o: P) -> bool = self.a == o.a // b is not compared
}

fn <T impl Hash> hash_of(const t: T) -> u64 {
    var h = Hasher(7)
    t.hash(&h)
    return h.finish()
}

fn <T impl Eq> same(const a: T, const b: T) -> bool = a == b

fn main() -> i32 {
    var a = (1, "x")
    var b = (1, "x")
    var c = (1, "y")
    if !(a == b) || a != b || a == c || !(a != c) {
        return 1
    }

    if !same(a, b) || same(a, c) {
        return 2
    }

    var v: [(i32, i32)] = [(1, 2), (3, 4)]
    if !((3, 4) in v) || (4, 3) in v {
        return 3
    }

    var s: {(i32, i32)} = {(1, 2), (5, 6)}
    s.insert((1, 2))
    if !((5, 6) in s) || (6, 5) in s || s.size() != 2 {
        return 4
    }

    var m: {(i32, string): i32} = {(1, "a"): 10, (2, "b"): 20}
    if !((2, "b") in m) || (2, "a") in m || m[(1, "a")] != 10 {
        return 5
    }

    // the order of the elements is part of the hash
    if hash_of(a) != hash_of(b) || hash_of((1, 2)) == hash_of((2, 1)) {
        return 6
    }

    // 17 elements of mixed types
    var w:  (i32, string, bool, char, u8, i64, u16, f64, i32, u32, i8, string, i32, i32, i32, u64, i32) = (1, "b", true, 'd', 5u8, 6i64, 7u16, 8.5, 9, 10u32, 11i8, "l", 13, 14, 15, 16u64, 17)
    var w2: (i32, string, bool, char, u8, i64, u16, f64, i32, u32, i8, string, i32, i32, i32, u64, i32) = (1, "b", true, 'd', 5u8, 6i64, 7u16, 8.5, 9, 10u32, 11i8, "l", 13, 14, 15, 16u64, 17)
    var w3: (i32, string, bool, char, u8, i64, u16, f64, i32, u32, i8, string, i32, i32, i32, u64, i32) = (1, "b", true, 'd', 5u8, 6i64, 7u16, 8.5, 9, 10u32, 11i8, "l", 13, 14, 15, 16u64, 18)
    if w != w2 || w == w3 || !same(w, w2) {
        return 7
    }

    var wv: [(i32, string, bool, char, u8, i64, u16, f64, i32, u32, i8, string, i32, i32, i32, u64, i32)] = [w]
    if !(w2 in wv) || w3 in wv {
        return 8
    }

    // a set keyed by three elements
    var ws: {(i32, string, i64)} = {(1, "a", 2i64)}
    if !((1, "a", 2i64) in ws) || (1, "a", 3i64) in ws {
        return 9
    }

    // 128 elements, the default --cmax-tuple-arity
    var g:  (i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32) = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128)
    var g2: (i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32) = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128)
    var g3: (i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32) = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 0)
    if g != g2 || g == g3 {
        return 10
    }

    var gv: [(i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32)] = [g]
    var gs: {(i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32)} = {g}
    var gm: {(i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32): i32} = {g: 1}
    if !(g2 in gv) || g3 in gv || !(g2 in gs) || g3 in gs || gm[g2] != 1 || g3 in gm {
        return 11
    }

    if hash_of(g) != hash_of(g2) || hash_of(g) == hash_of(g3) {
        return 12
    }

    // nested tuples
    var n1 = ((1, 'a'), (2.5, (true, "z")))
    var n2 = ((1, 'a'), (2.5, (true, "z")))
    var n3 = ((1, 'a'), (2.5, (false, "z")))
    if n1 != n2 || n1 == n3 {
        return 13
    }

    var ns: {((i32, i32), string)} = {((1, 2), "p")}
    if !(((1, 2), "p") in ns) || ((2, 1), "p") in ns {
        return 14
    }

    // a record element compares through its own op ==
    if (P{a: 1, b: 2}, 3) != (P{a: 1, b: 9}, 3) || (P{a: 1}, 3) == (P{a: 2}, 3) {
        return 15
    }

    var pv: [(P, string)] = [(P{a: 4}, "q")]
    if !((P{a: 4, b: 5}, "q") in pv) || (P{a: 5}, "q") in pv {
        return 16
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
