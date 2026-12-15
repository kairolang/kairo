// A diagnostic names an imported specialization by the alias its library
// prefers (libc++'s preferred_name), written as a path under cxx, the way
// clang prints it. A specialization with no such alias keeps its template
// spelling.

ffi "c++" import "string_view"
ffi "c++" import "string"
ffi "c++" import "vector"

fn main() {
    var a: i32 = 1
    var s: cxx::std::string_view = a
    var t: cxx::std::string = a
    var u: cxx::std::vector<i32> = a
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [SC028E]: cannot convert 'i32' to 'cxx::std::string_view'
// CHECK: error [SC028E]: cannot convert 'i32' to 'cxx::std::string'
// CHECK: error [SC028E]: cannot convert 'i32' to 'vector<i32, allocator<i32>>'
