// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
//
// An imported C++ comparison operator keeps its declared result type: an
// `int operator==` gives an i32 and a `Proxy operator==` gives a Proxy, not
// a bool (Kairo's own `op ==` must return bool, SC055E; C++ ones are not
// held to it).

ffi "c++" import "cxx_compare_result_type.h"

fn want_i32(x: i32) -> i32 { return x }
fn want_proxy(x: Proxy) -> i32 { return x.tag }

fn main() -> i32 {
    var a = IntCmp { v: 1 }
    var b = IntCmp { v: 1 }
    var e: i32 = a == b
    var l: i32 = a < b
    var p = PEq { v: 1 }
    var q = PEq { v: 1 }
    var s: Proxy = p == q
    var t = p < q
    if e != 7 || l != 0 || want_i32(a == b) != 7 { return 1 }
    if s.tag != 3 || want_proxy(p == q) != 3 || want_proxy(t) != 6 { return 2 }
    return 0
}
