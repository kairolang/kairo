ffi "c++" import "vector"

pub class Mv {
    pub var v: i32
    pub fn Mv(self) = default

    @move
    pub fn Mv(self, other: Self) {
        self.v = other.v
        other.v = 0
    }
}

fn add_string(const s: string) {
    var v: cxx::std::vector<string>
    v.push_back(s)
}

fn add_mv(const m: Mv) {
    var v: cxx::std::vector<Mv>
    v.push_back(m)
}

fn main() -> i32 {
    var s = "hello"
    add_string(s)
    var m = Mv()
    add_mv(m)
    return 0
}

// --- lit wiring ---
// A borrowed move-only value given to a C++ `const T&` that copies it
// (push_back): the borrow type-checks, and the copy the template body cannot
// make is one error at each Kairo call, none in the C++ headers.
// RUN: rm -rf %t.d
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="in instantiation of"
//
// CHECK-DAG: vector_move_only_const_copy.k:16:17: error [SC182E]: cannot copy a value of type 'string': it declares a move constructor and no copy constructor
// CHECK-DAG: vector_move_only_const_copy.k:21:17: error [SC182E]: cannot copy a value of type 'Mv': it declares a move constructor and no copy constructor
