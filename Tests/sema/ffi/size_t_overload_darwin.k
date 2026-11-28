// On Darwin size_t is `unsigned long` and uint64_t `unsigned long long`, two
// C++ types: `usize` picks the overload whose parameter is size_t's type, as
// clang does, and the call passes the argument as that type, so C++ calls
// the same overload. The source is size_t_overload.k (which runs it on the
// host); here its calls are read from the C++ the compiler writes for arm64
// Darwin, which this host cannot run.

// REQUIRES: sysroot-arm64-macosx
// RUN: { %kairo %S/size_t_overload.k --target=arm64-apple-macosx11.0 --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: { %kairo %S/size_t_overload.k --target=arm64-apple-macosx11.0 --print-ir 2>&1 || true; } | %FileCheck %s
// CHECK: ::std::to_string(static_cast<unsigned long>(
// CHECK: ::pick(static_cast<unsigned long>(
// CHECK: ::pick_signed(static_cast<long>(
// RUN: rm -rf %t.d && %kairo %S/size_t_overload.k --target=arm64-apple-macosx11.0 -c -o %t.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=OBJ --allow-empty
// OBJ-NOT: error
