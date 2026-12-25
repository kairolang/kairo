// C++ reaching into a Kairo `T?` or `string` through a member of the standard
// library type it resembles (inputs/host_member_hints) is told what to call.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kcc -c %S/inputs/host_member_hints/main.cpp -I %S/inputs/host_member_hints -o %t.d/main.o -Xkairo --cache-dir=%t.d/cache 2>&1 || true; } | %FileCheck %s
// CHECK: main.cpp:6:{{[0-9]+}}: error [CL001E]: no member named 'has_value' in 'builtin::Null<int>'
// CHECK: note [{{.*}}]: a Kairo 'T?' is 'builtin::Null<T>' in C++: test it with 'is_null()', then read it with '__value()'
// CHECK: main.cpp:7:{{[0-9]+}}: error [CL001E]: indirection requires pointer operand
// CHECK: note [{{.*}}]: a Kairo 'T?' is 'builtin::Null<T>' in C++
// CHECK: main.cpp:8:{{[0-9]+}}: error [CL001E]: no member named 'c_str' in 'builtin::string::string'
// CHECK: note [{{.*}}]: a Kairo 'string' has no 'c_str' member in C++: 'data()' and 'size()' give its bytes
