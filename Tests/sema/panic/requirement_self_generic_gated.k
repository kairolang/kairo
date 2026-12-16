// A panicking requirement of a generic interface whose result names `Self`
// stays SC116E, static or not, with a note at its result: there `Self` is
// `Grow<E>` over the interface's own parameters, which the substitution at
// a conformer or a call makes an instance that no longer reads as `Self`.
// A result `Self?` is seen through. A set that names `Self` is SC116E in
// any interface (`check`). The same results in an interface with no
// parameters work (Tests/codegen/panic/requirement_self_method.k), as does
// a result that does not name `Self` (`size`).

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
// CHECK: requirement_self_generic_gated.k:11:33: error [SC116E]: a panicking interface requirement whose result names 'Self' ('add') is not yet supported
// CHECK-NEXT: requirement_self_generic_gated.k:11:45: note [SC116N]: its result names 'Self' here
// CHECK: requirement_self_generic_gated.k:12:25: error [SC116E]: a panicking interface requirement whose result names 'Self' ('half') is not yet supported
// CHECK-NEXT: requirement_self_generic_gated.k:12:37: note [SC116N]: its result names 'Self' here
// CHECK: requirement_self_generic_gated.k:13:28: error [SC116E]: a panicking interface requirement whose result names 'Self' ('make') is not yet supported
// CHECK-NEXT: requirement_self_generic_gated.k:13:40: note [SC116N]: its result names 'Self' here
// CHECK: requirement_self_generic_gated.k:18:26: error [SC116E]: a panicking interface requirement whose result names 'Self' ('check') is not yet supported
// CHECK-NEXT: requirement_self_generic_gated.k:18:41: note [SC116N]: its result names 'Self' here
