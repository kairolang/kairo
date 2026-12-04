// `cxx` exists only in a file that imports a C++ header declaring `std`, so
// here `import cxx::std::vector` resolves nothing: R011E at the import,
// with a note saying where `cxx::std` comes from.

// CHECK: cxx_overlay_import_no_ffi.k:[[@LINE+2]]:1: error [R011E]: failed to resolve import path 'cxx::std::vector'
// CHECK-NEXT: note [{{.*}}]: 'cxx::std' is the C++ standard library, there only in a file that imports a C++ header declaring it
import cxx::std::vector

fn f() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error [
