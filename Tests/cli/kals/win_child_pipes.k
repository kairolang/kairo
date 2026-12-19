// The child-on-pipes functions of Analyzer/kals_io.h on Windows (kals_child_spawn
// and the poll, read, write, liveness and stop functions that go with it), driven
// by a program that spawns a copy of itself as an echo child: the command line's
// quoting of spaces, quotes, backslashes and UTF-8, a non-blocking read, the poll
// bits, byte-exact binary pipes, and no pipe end inherited by a sibling. Built
// for x86_64-windows-gnu and run under Wine.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, kcc, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc --target=x86_64-windows-gnu -std=c++20 -I %S/../../../Analyzer %S/inputs/kals_io_win.cpp -o %t.d/kio.exe
// RUN: %wine %t.d/kio.exe | %FileCheck %s --match-full-lines
// CHECK: spawned
// CHECK-NEXT: words round-trip
// CHECK-NEXT: empty pipe reads -2
// CHECK-NEXT: echo is byte exact
// CHECK-NEXT: pollv bits
// CHECK-NEXT: eof and exit
// CHECK-NEXT: stopped
// CHECK-NEXT: missing program is -1
// CHECK-NEXT: done
