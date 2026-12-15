// kals' clangd bridge: under --emit-headers-layout the body of a
// compile-time template joins its declaration's line only when it names
// nothing. `early` calls another module's bounded function for i64, whose
// conformance this module writes on a later line: above it the header has
// no such conformance. `width` names nothing and moves.

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/layout_witness_order && %kairo uses.k --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: sed -n 7p %t.d/h/uses.hh | %FileCheck %s --check-prefix=L7
// RUN: sed -n 10p %t.d/h/uses.hh | %FileCheck %s --check-prefix=L10
// RUN: printf '#include "uses.hh"\nstatic_assert(uses::early<char>() == 9 && uses::width<char>() == 1);\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty

// L7: early() noexcept;
// L10: width() noexcept {
// CXX-NOT: error
