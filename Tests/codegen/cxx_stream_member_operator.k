// A C++ class operand's member operator is chosen as C++ chooses it.
//
// A variable with no copy (a stream) at a forwarding reference that the
// callee hands back (libc++'s `_Stream&& operator<<(_Stream&&, const T&)`)
// is the lvalue it is, never the xvalue of a move: that template admits
// only an rvalue stream, so `oss << n` with a usize takes the member
// `operator<<(unsigned long)`. Ranked as an xvalue, the template is the one
// exact match and the backend gets a call with no viable function.
//
// A derived pointer converted to its base's pointer beats the same pointer
// converted to `const void*` ([over.ics.rank]/4.4): `ss << f.rdbuf()` takes
// `operator<<(basic_streambuf*)` rather than an ambiguity at one rank.
//
// The free operators (`const char*`, `std::string`) and a chained `<<`
// still apply, and the stream stays usable after each `<<`.

ffi "c++" import "fstream"
ffi "c++" import "iostream"
ffi "c++" import "sstream"
ffi "c++" import "string"
ffi "c++" import "cxx_stream_member_operator.h"

fn main() -> i32 {
    var path = "cxx_stream_member_operator.txt" // in %t.d, the RUN line's cwd
    {
        var out = cxx::std::ofstream(path.c_str())
        out << "alpha\nbeta\n"
    }

    var f  = cxx::std::ifstream(path.c_str())
    var ss = cxx::std::stringstream()
    ss << f.rdbuf()
    cxx::std::cout << ss.str()

    var oss       = cxx::std::ostringstream()
    var n:  usize = 42
    oss << n
    oss << " " << cxx::std::string("str")
    var k: i32 = 7
    oss << " " << k
    cxx::std::cout << oss.str() << "\n"

    // The same two rules without the library.
    var s        = memop::Sink()
    var m: usize = 5
    s << m
    cxx::std::cout << "sink usize " << s.last << "\n"
    s << memop::derived()
    cxx::std::cout << "sink derived " << s.last << "\n"
    cxx::std::cout << "pick derived " << memop::pick(memop::derived()) << "\n"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: rm -rf %t.d %t.exe
// RUN: mkdir -p %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/cache
// RUN: cd %t.d && %t.exe | %FileCheck %s
// CHECK: alpha
// CHECK-NEXT: beta
// CHECK-NEXT: 42 str 7
// CHECK-NEXT: sink usize 1
// CHECK-NEXT: sink derived 2
// CHECK-NEXT: pick derived 2
