// `-x kairo -` reads the source of one module from standard input. This
// file is piped into the compiler, built and run: its exit code is the
// program's.

fn main() -> i32 {
    return 7
}

// --- lit wiring ---
// REQUIRES: shell
// RUN: rm -f %t.exe
// RUN: %kairo -x kairo - -o %t.exe < %s
// RUN: { %t.exe; echo "exit=$?"; } | %FileCheck %s
// CHECK: exit=7
