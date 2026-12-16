// A panicking requirement of a generic interface whose result names `Self`
// is accepted, static or not, `Self?` included (it runs in
// Tests/codegen/panic/requirement_self_generic.k). A set that names `Self`
// is SC116E in any interface (`check`), with a note at its result.

interface <E> Grow {
    fn add(const self, o: Self) panic(E) -> Self
    fn half(const self) panic(E) -> Self?
    static fn make(v: i32) panic(E) -> Self
    fn size(const self) panic(E) -> i32
}

interface Fail {
    fn check(const self) panic(Self) -> i32
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: requirement_self_generic_gated.k:14:26: error [SC116E]: a panicking interface requirement whose result names 'Self' ('check') is not yet supported
// CHECK-NEXT: requirement_self_generic_gated.k:14:41: note [SC116N]: its result names 'Self' here
