// A vector is a key where its element is Hash: the byte vector of a set and
// of a map, a vector of a class that implements Hash, and a vector of
// strings. Equal contents find the entry; the same bytes in another order,
// and the empty vector, are other keys.

class P {
    pub var x: i32

    pub fn P(self, x: i32) {
        self.x = x
    }

    pub fn op == (const self, const o: P) -> bool {
        return self.x == o.x
    }

    pub fn hash(const self, @inout h: Hasher) {
        h.write_u64(self.x as u64)
    }
}

extend P impl Hash { }

fn main() -> i32 {
    var hs: HashSet<[u8]> = HashSet<[u8]>()
    var a: [u8] = [1, 2]
    hs.insert(a.copy())
    var b: [u8] = [1, 2]
    var c: [u8] = [2, 1]
    var d: [u8] = []
    if !(b in hs) || c in hs || d in hs {
        return 10
    }
    hs.insert(b.copy())
    if hs.size() != 1 {
        return 11
    }
    hs.insert(d.copy())
    if !(d in hs) || hs.size() != 2 {
        return 12
    }

    var m: {[u8]: i32} = {}
    m.insert(a.copy(), 7)
    if m[b.copy()] != 7 || !(b in m) || c in m {
        return 13
    }
    m[b.copy()] = 8
    if m.size() != 1 || m[a.copy()] != 8 {
        return 14
    }

    var ps: [P] = [P(1), P(2)]
    var ps2: [P] = [P(1), P(2)]
    var ps3: [P] = [P(2), P(1)]
    var pm: {[P]: i32} = {}
    pm.insert(ps.copy(), 3)
    if !(ps2 in pm) || ps3 in pm || pm[ps2.copy()] != 3 {
        return 15
    }
    var pset: {[P]} = {}
    pset.insert(ps.copy())
    if !(ps2 in pset) || ps3 in pset {
        return 16
    }

    var ss: {[string]} = {}
    var sv: [string] = ["a", "b"]
    ss.insert(sv.copy())
    var sv2: [string] = ["a", "b"]
    if !(sv2 in ss) {
        return 17
    }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
