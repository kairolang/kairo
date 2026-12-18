// Keys of C++ hash containers that are not records: a plain enum, a tuple with
// an element that is not Eq or Hash, and a generic record whose instance does
// not conform. SC162E at the use, none reaches clang's disabled std::hash.
// A tuple of conforming elements is accepted.

ffi "c++" import "unordered_map"
ffi "c++" import "unordered_set"

enum Color { Red, Green }

class N { pub var a: i32 = 0 }

class <T impl Eq> NoHashGen {
    pub var a: T
    fn NoHashGen(self, a: T) { self.a = a }
    pub fn op == (const self, const other: NoHashGen<T>) -> bool { return self.a == other.a }
}

fn main() -> i32 {
    var m = cxx::std::unordered_map<Color, i32>()
    var t = cxx::std::unordered_set<(i32, N)>()
    var u = cxx::std::unordered_set<(i32, f64)>()
    var g = cxx::std::unordered_map<NoHashGen<i32>, i32>()
    var ok = cxx::std::unordered_set<(i32, i32)>()
    return (m.size() + t.size() + u.size() + g.size() + ok.size()) as i32
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: cxx_hash_key_enum_tuple_generic_nonconforming.k:20:{{[0-9]+}}: error [SC162E]: 'Color' does not conform to 'Hash'
// CHECK-DAG: cxx_hash_key_enum_tuple_generic_nonconforming.k:21:{{[0-9]+}}: error [SC162E]: '(i32, N)' does not conform to 'Hash'
// CHECK-DAG: cxx_hash_key_enum_tuple_generic_nonconforming.k:22:{{[0-9]+}}: error [SC162E]: '(i32, f64)' does not conform to 'Hash'
// CHECK-DAG: cxx_hash_key_enum_tuple_generic_nonconforming.k:23:{{[0-9]+}}: error [SC162E]: 'NoHashGen<i32>' does not conform to 'Hash'
// CHECK-NOT: cxx_hash_key_enum_tuple_generic_nonconforming.k:24:{{[0-9]+}}: error
// CHECK-NOT: CL00{{[0-9]}}E
