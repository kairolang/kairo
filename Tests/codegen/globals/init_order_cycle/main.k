// Initialization order through an import cycle. The walk enters the cycle
// at cyc_a, the file this one imports first; cyc_b's import of cyc_a leads
// back into a file whose imports are still being walked and is skipped, so
// cyc_b runs first, then cyc_a, then solo (imported after cyc_a), then this
// file. cyc_b reads cyc_a's global before cyc_a's initializer ran: 0.

ffi "c" import "stdio.h"

import self::cyc_a
import self::solo

fn note() -> i32 {
    printf("main a=%d solo=%d\n", cyc_a::seen, solo::seen)
    return 1
}

var seen: i32 = note()

fn main() -> i32 {
    return seen - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/host 2>&1 | %FileCheck %s --check-prefix=WARN
// WARN: warning [R058W]: import cycle: cyc_a.k -> cyc_b.k -> cyc_a.k
// RUN: %t.exe | %FileCheck %s --check-prefix=ORDER
// ORDER:      cyc_b a=0
// ORDER-NEXT: cyc_a b=1
// ORDER-NEXT: solo
// ORDER-NEXT: main a=1 solo=1
