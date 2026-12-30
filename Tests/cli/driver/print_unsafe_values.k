// --print-unsafe takes own or all, bare means own, and the run stops after the
// type check: no executable is written

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s --print-unsafe -o %t.exe
// RUN: %kairo --print-unsafe %s -o %t.exe
// RUN: %kairo %s --print-unsafe=own -o %t.exe
// RUN: %kairo %s --print-unsafe=all -o %t.exe
// RUN: test ! -e %t.exe
// RUN: { %kairo %s --print-unsafe=some 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: error [U003E]: invalid value 'some' for flag '--print-unsafe'; accepted: own, all
