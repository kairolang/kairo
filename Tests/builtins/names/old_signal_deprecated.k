// `SIGNAL` still names the enum of `__builtin_signal`, variants included, and warns with the name that replaces it.

import std::io

fn main() -> i32 {
    var a: SIGNAL       = SIGNAL::SIGINT
    var b: SignalNumber = SignalNumber::SIGINT
    if (a as i32) == (b as i32) {
        io::println("OK")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %t.exe | %FileCheck %s
// WARN: warning [SC146W]: 'SIGNAL' is deprecated: use SignalNumber
// CHECK: OK
