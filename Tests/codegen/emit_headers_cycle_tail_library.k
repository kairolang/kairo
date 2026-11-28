// kals' clangd bridge over a module whose header reaches the library's
// include cycle (containers/slice and containers/vector import each
// other): with --emit-headers-line-directives and --emit-headers-layout, a
// header in the cycle keeps its declarations in `X.hh` and writes the rest
// to `X.tail.hh`, and the module's own header compiles whichever mode wrote
// it. No header has a declaration part `X.decl.hh` in these modes; a header
// outside the cycle has no tail.

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '#include "left.hh"\nint f() { return 0; }\n' > %t.d/use.cc

// RUN: cd %S/../cli/kcc/inputs/panic_headers && %kairo left.k --type-check-only --emit-headers %t.d/lines --emit-headers-line-directives
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lines -I %S/../../Lib %t.d/use.cc
// RUN: test -e %t.d/lines/builtin/containers/slice.tail.hh && test -e %t.d/lines/builtin/containers/vector.tail.hh
// RUN: test ! -e %t.d/lines/builtin/containers/slice.decl.hh && test ! -e %t.d/lines/left.tail.hh
// RUN: head -2 %t.d/lines/builtin/containers/slice.hh | %FileCheck %s --check-prefix=ENTRY

// Re-emitting over the same directory compares each file of a header on
// its own: a tail that differs is written again even when the header
// proper is unchanged.
// RUN: echo stale > %t.d/lines/builtin/containers/slice.tail.hh
// RUN: cd %S/../cli/kcc/inputs/panic_headers && %kairo left.k --type-check-only --emit-headers %t.d/lines --emit-headers-line-directives
// RUN: not grep -qx stale %t.d/lines/builtin/containers/slice.tail.hh
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lines -I %S/../../Lib %t.d/use.cc

// RUN: cd %S/../cli/kcc/inputs/panic_headers && %kairo left.k --type-check-only --emit-headers %t.d/lay --emit-headers-layout
// RUN: %clangxx -std=c++23 -fsyntax-only -I %t.d/lay -I %S/../../Lib %t.d/use.cc
// RUN: test -e %t.d/lay/builtin/containers/slice.tail.hh && test -e %t.d/lay/builtin/containers/vector.tail.hh
// RUN: test ! -e %t.d/lay/builtin/containers/slice.decl.hh && test ! -e %t.d/lay/left.tail.hh
// RUN: test -e %t.d/lay/left.hh.prelude
// RUN: sed -n 3p %t.d/lay/left.hh | %FileCheck %s --check-prefix=L3

// ENTRY: #line 2 "{{.*}}/builtin/containers/slice.hh"
// ENTRY-NEXT: #pragma once

// L3: left(signed int k) noexcept;
