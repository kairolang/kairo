// A C++ file that includes a .k file gets the C headers the .k file imports by
// the name the import gives them, found on the search path. The C++ library
// wraps the C headers (<math.h>, <errno.h>) and reaches the C library's own with
// #include_next, which finds the wrapper itself again when it was entered by path.
// Each header compiles before and after <iostream>, and before and after its
// <c...> partner (inputs/ffi_c_header_order: one .k file for each header, since
// the .k files of one run share their headers).
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: for h in math stdlib stdio string wchar errno; do for o in iostream c$h; do \
// RUN:   printf '#include <%%s>\n#include "use_%%s.k"\nint main() { return use_%%s::one() - 1; }\n' $o $h $h > after_$o.$h.cpp; \
// RUN:   printf '#include "use_%%s.k"\n#include <%%s>\nint main() { return use_%%s::one() - 1; }\n' $h $o $h > before_$o.$h.cpp; \
// RUN:   for w in after before; do %kcc -fsyntax-only -I %S/inputs/ffi_c_header_order ${w}_$o.$h.cpp >> %t.d/log 2>&1 \
// RUN:     || echo "failed: $h.h $w <$o>" >> %t.d/log; done; done; done
// RUN: echo "every order tried" >> %t.d/log && %FileCheck %s --input-file=%t.d/log
// CHECK-NOT: {{.+}}
// CHECK:     every order tried

// The C library's macros reach the host, and the program links and runs.
// RUN: rm -f %t.exe
// RUN: %kcc %S/inputs/ffi_c_header_order/math_main.cpp -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=MAIN --match-full-lines
// MAIN:       1
