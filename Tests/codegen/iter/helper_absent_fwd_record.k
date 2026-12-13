// The `__kairo_each` / `__kairo_at` helper templates are written only for a
// unit that declares a generator. A record the unit merely names through a
// pointer is forward-declared, so builtin::string's generator methods do
// not count.

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --implicit-check-not=__kairo_each --implicit-check-not=__kairo_at
// CHECK: size_of

fn size_of(s: *string) -> usize {
    return 1
}

fn main() -> i32 {
    return 0
}
