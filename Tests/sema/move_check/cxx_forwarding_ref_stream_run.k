// `os << s` twice on one ostringstream: the stream stays live after each
// `<<` and both writes land in it.

ffi "c++" import "sstream"
ffi "c++" import "string"

fn main() -> i32 {
    var s  = cxx::std::string("ab")
    var os = cxx::std::ostringstream()
    os << s
    os << s
    os << "c"
    return os.str().size() as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 5
