// --signed-wrap is -fwrapv, which only C and C++ code reads: Kairo's own
// integer arithmetic wraps in every build (no `nsw`, `a + 1 > a` is `a !=
// MAX`), with or without the flag. The help text says which.

fn bumps(a: i32) -> bool { return a + 1 > a }

fn main() -> i32 { return if bumps(5) => 1 else => 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --help | %FileCheck %s --check-prefix=HELP
// HELP: --signed-wrap
// HELP-SAME: C and C++ code
// HELP-SAME: Kairo's own integer arithmetic always wraps
// RUN: rm -rf %t.d && mkdir -p %t.d/off %t.d/on && cp %s %t.d/w.k
// RUN: cd %t.d && %kairo -O2 --emit llvm-ir --cache-dir off w.k
// RUN: cd %t.d && %kairo -O2 --signed-wrap --emit llvm-ir --cache-dir on w.k
// RUN: %FileCheck %s --check-prefix=IR --input-file=%t.d/off/w.ll
// RUN: %FileCheck %s --check-prefix=IR --input-file=%t.d/on/w.ll
// IR-LABEL: define {{.*}}bumps
// IR-NOT: add nsw
// IR: icmp ne i32 %a, 2147483647
