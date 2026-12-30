// The cases of crash_not_dropped_run.k whose functions write no promise rest
// on an inferred mark, which a user file gets with -finfer-purity: the same
// source built with it prints the same.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %S/crash_not_dropped_run.k -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %S/crash_not_dropped_run.k --check-prefix=NONE
// RUN: for n in $(seq 21); do %t.exe $(seq $n) 2>&1; echo "exit $?"; done | %FileCheck %S/crash_not_dropped_run.k --implicit-check-not=after
// RUN: %kairo %S/crash_not_dropped_run.k -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %S/crash_not_dropped_run.k --check-prefix=NONE
// RUN: for n in $(seq 21); do %t.o2.exe $(seq $n) 2>&1; echo "exit $?"; done | %FileCheck %S/crash_not_dropped_run.k --implicit-check-not=after
