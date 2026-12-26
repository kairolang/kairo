// `x as string` on a `var x? = ...` binding that `if x?` has narrowed to non-null
// converts the payload: nullables.mdx, Narrowing, says a known non-null nullable
// "is used as its `T` directly, with no syntax at the use", and lists `as string`
// among operators on a value. `f"{x}"` and `x.append_to(&s)` work on the same
// binding.

import std::io

fn main() -> i32 {
    var r?  = i32::from_string("12")
    if r? {
        var by = r as string
        io::println(by)
    }

    var f? = f64::from_string("2.5")
    if f? {
        var by = f as string
        io::println(by)
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 12
// CHECK: 2.5
