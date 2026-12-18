// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
//
// An unscoped C++ enum takes part in `& | ^ ~` as C++'s integral promotion
// does: its operands are integers (`flags & kIsRate` of benchmark.h).

ffi "c++" import "unscoped_enum_bitwise.h"

fn main() -> i32 {
    var c = Counter()
    if (c.flags & Counter::kIsRate) == 0 { return 1 }
    if (c.flags & Counter::kAvg) != 0 { return 2 }
    var both: i32 = Counter::kIsRate | Counter::kAvg
    if both != 3 { return 3 }
    if (Counter::kIsRate ^ Counter::kIsRate) != 0 { return 4 }
    var inv: i32 = ~Counter::kNone
    if inv != -1 { return 5 }
    if (c.flags & 1) != 1 { return 6 }

    // fixed unsigned 32-bit: the result is unsigned, so the top bit stays
    var hi: u32 = uHigh | uA
    if hi != 0x80000001 { return 7 }
    var nu: u32 = ~uA
    if nu != 0xFFFFFFFE { return 8 }

    // fixed 8-bit: promotes to int
    var nb: i32 = ~bA
    if nb != -2 { return 9 }
    var ob: i32 = bA | bB
    if ob != 3 { return 10 }
    return 0
}
