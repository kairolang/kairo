// A C++ function template or C++ overload set named as an argument is the
// member its function pointer parameter picks ([over.over]), a template's
// arguments deduced from that parameter ([temp.deduct.funcaddr]). So
// `cout << endl` passes endl<char, char_traits<char>> to the manipulator
// overload of operator<<, and `s << bump` passes bump<Stream>.

ffi "c++" import "iostream"
ffi "c++" import "cxx_fn_template_arg.hh"

fn main() -> i32 {
    cxx::std::cout << "line" << cxx::std::endl
    var s = Stream()
    s << 2 << bump
    cxx::std::cout << s.n << cxx::std::endl
    cxx::std::cout << apply(twice_t, 4) << cxx::std::endl
    cxx::std::cout << apply2(ident) << cxx::std::endl
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s

// CHECK: line
// CHECK-NEXT: 102
// CHECK-NEXT: 8
// CHECK-NEXT: 4
