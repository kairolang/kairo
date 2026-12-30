// The initializer of an imported record's field has its effect at every
// construction in this file, by the record's own rules.

import self::inputs::ticket_lib
import std::io::println

@no_inline
fn take_one() -> i32 {
    var t = ticket_lib::Ticket {}
    return 1
}

@no_inline
fn take() -> ticket_lib::Ticket {
    return ticket_lib::Ticket {}
}

fn main() -> i32 {
    take_one()
    take_one()
    println(f"taken {ticket_lib::taken()}")
    println(f"numbers {take().number} {take().number}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      taken 2
// CHECK-NEXT: numbers 3 4
