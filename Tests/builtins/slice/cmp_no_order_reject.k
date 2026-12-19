// op <=> needs an ordered element type.
// RUN: { %kairo --type-check-only %s || true; } 2>&1 | %FileCheck %s

struct Raw { var n: i32 }

fn main() -> i32 {
    var a = [Raw { n: 1 }]
    var b = [Raw { n: 2 }]
    // CHECK: error [SC162E]: 'Raw' does not conform to 'Ord'
    var r = a[..] <=> b[..]
    return 0
}
