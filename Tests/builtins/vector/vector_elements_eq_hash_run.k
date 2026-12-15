// A vector is Eq where its element is and Hash where its element is, so a
// vector can be the element of `x in v` (`[[i32]]`), of a set (`{[i32]}`)
// and the key of a map (`{[u8]: V}`). Its own `op ==` keeps comparing with
// a slice or an array on either side.

fn main() -> i32 {
    var a: [i32] = [1, 2]
    var b: [i32] = [1, 2]
    var c: [i32] = [1, 3]
    if !(a == b) || a == c || !(a != c) {
        return 10
    }

    var arr: [i32; 2]     = [1, 2]
    var s:   [const i32;] = arr
    if !(a == arr) || !(arr == a) || !(a == s) || !(s == a) {
        return 11
    }

    var one: [i32; 1] = [9]
    if a == one || !(a != one) {
        return 12
    }

    var vv: [[i32]] = [[1], [2, 3]]
    var w:  [i32]   = [2, 3]
    var z:  [i32]   = [2]
    if !(w in vv) || z in vv {
        return 13
    }

    var other: [[i32]] = [[1, 2], [3]]
    if vv == other {
        return 14
    }

    // the count is hashed first, so [[1], [2, 3]] and [[1, 2], [3]] differ
    var st: {[[i32]]} = {}
    st.insert(vv.copy())
    if !(vv in st) || other in st {
        return 15
    }

    var set: {[i32]} = {[1], [2, 3]}
    if !(w in set) || z in set {
        return 16
    }

    var m: {[u8]: i32} = {}
    var k: [u8]        = [1, 2]
    m[k] = 7
    var k2: [u8] = [1, 2]
    var k3: [u8] = [2, 1]
    if !(k2 in m) || k3 in m {
        return 17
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
