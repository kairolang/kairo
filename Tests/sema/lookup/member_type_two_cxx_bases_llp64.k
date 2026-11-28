// On LLP64 (and on 32-bit targets) `int` and `long` are one Kairo type, i32,
// and two C++ types. Two bases' typedefs of them are ambiguous through a
// class deriving both, as clang says; two typedefs of `int` are not. The
// source and the checks are member_type_two_cxx_bases.k's.

// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: { %kairo %S/member_type_two_cxx_bases.k --target=x86_64-windows-gnu --type-check-only 2>&1 || true; } | %FileCheck %S/member_type_two_cxx_bases.k
