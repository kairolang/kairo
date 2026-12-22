// The message of an `eval assert` only an instance decides is its value:
// escapes decoded, a raw string as written, parts joined, and a macro's
// text where a macro writes it. An empty one says nothing.

ffi "c++" import "type_traits";

macro WHY! { "from a macro" }

fn <T> need() -> i32 {
    eval assert cxx::std::is_integral<T>::value, WHY!
    eval assert cxx::std::is_integral<T>::value, "caf\xe9 \"q\" \x41"
    eval assert cxx::std::is_integral<T>::value, r"raw \d"
    eval assert cxx::std::is_integral<T>::value, "one " "two"
    eval assert cxx::std::is_integral<T>::value, ""
    return 1
}

fn main() -> i32 { return need<i32>() + need<f32>() }

// --- lit wiring ---
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: invalid escape
// CHECK: [[@LINE-13]]:{{[0-9]+}}: error [CL001E]: static assertion failed due to requirement '{{.*}}': from a macro
// CHECK: [[@LINE-13]]:{{[0-9]+}}: error [CL001E]: static assertion failed due to requirement '{{.*}}': café "q" A
// CHECK: [[@LINE-13]]:{{[0-9]+}}: error [CL001E]: static assertion failed due to requirement '{{.*}}': raw \d
// CHECK: [[@LINE-13]]:{{[0-9]+}}: error [CL001E]: static assertion failed due to requirement '{{.*}}': one two
// CHECK: [[@LINE-13]]:{{[0-9]+}}: error [CL001E]: static assertion failed due to requirement '{{[^']*}}'{{$}}
