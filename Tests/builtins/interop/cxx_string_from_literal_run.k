// A C++ std::string built from a Kairo string literal compiles and keeps
// the literal's bytes, plain and optimised.

// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo -O2 %s -o %t.o2.exe --cache-dir %t.d2
// RUN: %t.o2.exe

ffi "c++" import "string"

fn main() -> i32 {
    var s = cxx::std::string("hello")
    var e = cxx::std::string("")
    if s.size() != 5 { return 1 }
    if e.size() != 0 { return 2 }
    return 0
}
