// A field named beyond ASCII is spelled as written in the SC179E of a value
// used before the field is set, a nested one by its path from the value.

struct In { var größe: *i32; var b: i32 = 0 }
struct Out { var é: In; var c: i32 = 0 }

fn use(o: Out) -> i32 {
    return o.c
}

fn main() -> i32 {
    var o: Out
    return use(o)
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: [[@LINE-6]]:16: error [SC179E]: 'o' is used before its field 'é.größe' is set
