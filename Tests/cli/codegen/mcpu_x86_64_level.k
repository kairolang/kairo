// --mcpu takes an x86-64 level (x86-64-v2, -v3, -v4) as the target CPU. A
// level has no tuning model of its own, so the line keeps its tuning rather
// than tune for the level (cc1 rejects a level as -tune-cpu), and the compile
// reaches the backend. A real CPU name is still tuned for.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// The levels are x86 CPUs. The object is only compiled, never run, so the
// host needs none of the level's features.
// REQUIRES: host-x86_64
// RUN: %kairo %s --print-clang-args --mcpu=x86-64-v3 | %FileCheck %s --check-prefix=V3
// V3-NOT: -tune-cpu x86-64-v3
// V3: -target-cpu x86-64-v3
// V3-NOT: -tune-cpu x86-64-v3

// RUN: %kairo %s --print-clang-args --mcpu=skylake | %FileCheck %s --check-prefix=CPU
// CPU: -target-cpu skylake -tune-cpu skylake

// RUN: rm -f %t.v2.o %t.v3.o %t.v4.o
// RUN: %kairo %s -c -o %t.v2.o --mcpu=x86-64-v2
// RUN: %kairo %s -c -o %t.v3.o --mcpu=x86-64-v3
// RUN: %kairo %s -c -o %t.v4.o --mcpu=x86-64-v4
// RUN: test -s %t.v2.o && test -s %t.v3.o && test -s %t.v4.o
