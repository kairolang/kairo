// What `import cxx::...` refuses, each at the import, and the names the file
// still gets: a name no imported header declares (R015E, with a note at the
// header imports), a member of `cxx` other than `std`, a path through a
// class, `cxx` alone (R053E), a path binding `std` (bare `std` is Kairo's),
// `*` over a C++ namespace, and a `pub` re-export. The last two still bind
// the names they spell, for this file only.

ffi "c++" import "vector"

// CHECK: cxx_overlay_import_errors.k:[[@LINE+2]]:18: error [R015E]: 'no_such_name' is not declared in 'cxx::std'
// CHECK: cxx_overlay_import_errors.k:8:1: note [{{.*}}]: a C++ name is found only in the headers this file imports
import cxx::std::no_such_name
// CHECK: cxx_overlay_import_errors.k:[[@LINE+2]]:13: error [R015E]: 'nope' is not declared in 'cxx'
// CHECK: note [{{.*}}]: 'cxx' has one member, 'std': the C++ standard library
import cxx::nope
// CHECK: cxx_overlay_import_errors.k:[[@LINE+2]]:26: error [R015E]: 'cxx::std::vector' is not a namespace; 'iterator' cannot be imported through it
// CHECK: note [{{.*}}]: 'cxx::std::vector' is declared here
import cxx::std::vector::iterator
// CHECK: cxx_overlay_import_errors.k:[[@LINE+1]]:1: error [R053E]: 'cxx' cannot be imported on its own: its one member is 'std'; import a name from 'cxx::std'
import cxx
// CHECK: cxx_overlay_import_errors.k:[[@LINE+1]]:13: error [R001E]: 'import cxx::std' would bind 'std', which names Kairo's standard library; import the C++ name under another name with 'as'
import cxx::std
// CHECK: cxx_overlay_import_errors.k:[[@LINE+1]]:1: error [R001E]: 'cxx::std' is a C++ namespace and cannot be imported with '*': name each item, as in 'import cxx::std::{a, b}'
import cxx::std::*
// CHECK: cxx_overlay_import_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [R001E]: 'cxx::std' is a C++ namespace and cannot be imported with '*'
import cxx::std::{vector as V3, *}
// CHECK: cxx_overlay_import_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [R001E]: a C++ name cannot be re-exported: 'pub import cxx::std::vector' would hand it to every importer
pub import cxx::std::vector as V2

fn sizes() -> usize {
    var a: V2<i32>
    var b: V3<i32>
    return a.size() + b.size()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error [
