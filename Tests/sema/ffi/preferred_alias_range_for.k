// A header that instantiates a range-for over a vector still lets a
// message name `std::basic_string<char>` by the alias its library prefers.
ffi "c++" import "preferred_alias_range_for.h"

fn takes(const s: cxx::std::string) -> i32 { return 1 }

fn main() -> i32 {
    var n: i32 = 5
    return takes(n)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='basic_string<'
// CHECK: preferred_alias_range_for.k:9:12: error [SC063E]: no matching overload for call to 'takes'
// CHECK: candidate not viable: cannot convert argument of type 'i32' to parameter 's' of type 'cxx::std::string'
