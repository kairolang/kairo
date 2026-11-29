// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 3
// A primitive written bare, or as a generic argument of a C++ template, is
// the primitive; only a primitive after `::` is rejected
// (primitive_in_scope_reject.k).

ffi "c++" import "vector"

struct <T> Box { var t: T }

fn main() -> i32 {
    var v: cxx::std::vector<i32>
    v.push_back(1)
    var w: cxx::std::vector<f64>
    w.push_back(1.0)
    var b = Box<i32>{ t: 1 }
    var x: i32 = v[0] + (w[0] as i32) + b.t
    return x
}
