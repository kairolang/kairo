// A map or set literal passed as an argument is built at its parameter's
// key, value and element types (primitives.mdx, Literal inference), so a
// value past i32 keeps its digits and nested literals take their types too.

import std::io::println

fn show(const m: {i64: i64}) -> i64 {
    var sum: i64 = 0
    for *en in m.entries() {
        println(f"{en->key} {en->value}")
        sum += en->value
    }
    return sum
}

fn count(const s: {u64}) -> usize { return s.size() }

fn lens(const m: {i64: [i64]}) -> usize {
    var n: usize = 0
    for *en in m.entries() { n += en->value.size() }
    return n
}

fn main() -> i32 {
    var total = show({1: 10, 2: 5000000000})
    println(f"total {total}")
    println(f"set {count({1, 2, 3})}")
    println(f"nested {lens({1: [2, 3], 4: [5]})}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 1 10
// OUT-NEXT: 2 5000000000
// OUT-NEXT: total 5000000010
// OUT-NEXT: set 3
// OUT-NEXT: nested 3
