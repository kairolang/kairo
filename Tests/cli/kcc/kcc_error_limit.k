// kcc reads -ferror-limit= for the whole run: clang's own cap on a C/C++
// input and kairo's error budget (--cmax-errors) for every diagnostic that
// reaches the engine. A user's =0 lifts both; without it the first 19 errors
// are all a run reports.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t
// RUN: printf '#define E(n) int a##n = u##n;\nE(1) E(2) E(3) E(4) E(5) E(6) E(7) E(8) E(9) E(10) E(11) E(12) E(13) E(14) E(15) E(16) E(17) E(18) E(19) E(20) E(21) E(22) E(23) E(24) E(25) E(26) E(27) E(28) E(29) E(30)\n' > %t/many.c
// RUN: not %kcc -c %t/many.c -o %t/many.o > %t/default.out 2>&1
// RUN: %FileCheck %s --check-prefix=DEFAULT < %t/default.out
// DEFAULT: too many errors emitted
// RUN: not %kcc -c -ferror-limit=0 %t/many.c -o %t/many.o > %t/zero.out 2>&1
// RUN: %FileCheck %s --check-prefix=ZERO < %t/zero.out
// ZERO: undeclared identifier 'u30'
// ZERO-NOT: too many errors
// RUN: not %kcc -c -ferror-limit=2 %t/many.c -o %t/many.o > %t/two.out 2>&1
// RUN: %FileCheck %s --check-prefix=TWO < %t/two.out
// TWO: undeclared identifier 'u2'
// TWO-NOT: undeclared identifier 'u3'
