// Keys of C++ hash containers whose Hash comes from `extend K impl Hash`, a
// generic record that conforms per instance, and a container that names its
// own hasher (so the default std::hash is never consulted): all accepted and run.

ffi "c++" import "unordered_map"

class Ext {
    pub var a: i32 = 0
    fn Ext(self, a: i32) { self.a = a }
    pub fn op == (const self, const other: Ext) -> bool { return self.a == other.a }
}

extend Ext impl Hash {
    fn hash(const self, @inout h: Hasher) { h.write_u64(self.a as u64) }
}

class <T impl Hash> Gen impl Hash {
    pub var a: T
    fn Gen(self, a: T) { self.a = a }
    fn hash(const self, @inout h: Hasher) { self.a.hash(&h) }
    pub fn op == (const self, const other: Gen<T>) -> bool { return self.a == other.a }
}

class Bare {
    pub var a: i32 = 0
    fn Bare(self, a: i32) { self.a = a }
    pub fn op == (const self, const other: Bare) -> bool { return self.a == other.a }
}

struct BareHash {
    fn op () (const self, const b: Bare) -> usize { return b.a as usize }
}

fn main() -> i32 {
    var m = cxx::std::unordered_map<Ext, i32>()
    m[Ext(1)] = 2
    var g = cxx::std::unordered_map<Gen<i32>, i32>()
    g[Gen<i32>(1)] = 2
    var h = cxx::std::unordered_map<Bare, i32, BareHash>()
    h[Bare(1)] = 2
    return (m.size() + g.size() + h.size()) as i32
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 3
