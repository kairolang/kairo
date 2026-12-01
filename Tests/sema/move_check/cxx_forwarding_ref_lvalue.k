// A variable passed to a C++ forwarding reference (`S&&` on the function's
// own template parameter) stays live when the function returns that same
// parameter by reference: `out << s` on an ofstream reaches libc++'s
// `_Stream&& operator<<(_Stream&&, const _Tp&)` and leaves `out` usable. A
// forwarding function that returns anything else moves its argument, and so
// does a plain `T&&` parameter.

ffi "c++" import "fstream"
ffi "c++" import "sstream"
ffi "c++" import "string"
ffi "c++" import "cxx_forwarding_ref.h"

fn write_twice() {
    var s   = cxx::std::string("abc")
    var out = cxx::std::ofstream("/dev/null", cxx::std::ios::binary)
    out << s
    out << s
    out << "x"
    out << "y"
}

fn stream_twice() -> usize {
    var s  = cxx::std::string("ab")
    var os = cxx::std::ostringstream()
    os << s
    os << s
    return os.str().size()
}

fn forward_twice() -> i32 {
    var r = fw::Res()
    fw::fwd(r)
    fw::fwd_l(r)
    return r.v
}

fn eat_then_read() -> i32 {
    var r = fw::Res()
    fw::eat(r)
    return r.v
}

fn take_then_read() -> i32 {
    var r = fw::Res()
    fw::take(r)
    return r.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: cxx_forwarding_ref_lvalue.k:40:12: error [SC052E]: 'r' is used after being moved
// CHECK: cxx_forwarding_ref_lvalue.k:46:12: error [SC052E]: 'r' is used after being moved
