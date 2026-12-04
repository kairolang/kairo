// A type-level append chain: a partial specialization whose pattern ends
// with a type pack and whose own parameter carries an interface bound.
// `subset_impl<A, S, V, Rest...>::with_value` appends V to S through the
// bound's generic associated type and hands on the rest; with no value left
// only the primary matches. The chain is read through aliases and each step
// compared with the type written out (`same` is SC300E where they differ).
interface Appendable {
    type <T> append
}

struct <...Values> value_sequence {
    type <Value> append = value_sequence<Values..., Value>
}

struct <...Types> type_sequence {
    type <Type> append = type_sequence<Types..., Type>
}

struct <T, V, ...A> subset_impl

struct <Accumulated, Subset impl Appendable, FirstValue, ...OtherValues> subset_impl<Accumulated, Subset, FirstValue, OtherValues...> {
    type with_value = subset_impl<
        Accumulated,
        Subset::append<FirstValue>,
        OtherValues...
    >
}

type v0 = subset_impl<i32, value_sequence<i8>, i16, i64>
type v1 = v0::with_value
type v2 = v1::with_value
type t0 = subset_impl<bool, type_sequence<u8>, u16>
type t1 = t0::with_value

fn <T, U> same() -> i32 requires __builtin_is_same<T, U>() {
    return 0
}

fn main() -> i32 {
    var unrelated: i32 = "text"                         // [bad]
    var wrong = same<v1, v2>()                          // [differ]
    var a = same<v1, subset_impl<i32, value_sequence<i8, i16>, i64>>()
    var b = same<v2, subset_impl<i32, value_sequence<i8, i16, i64>>>()
    var c = same<t1, subset_impl<bool, type_sequence<u8, u16>>>()
    return a + b + c
}

// --- lit wiring -----------------------------------------------------------
// RUN: sed -e 's|.*// \[bad\]$||' -e 's|.*// \[differ\]$||' %s > %t.k
// RUN: %kairo %t.k --type-check-only
// An unrelated error is reported: nothing at the specialization stops the
// file being checked.
// RUN: sed 's|.*// \[differ\]$||' %s > %t.bad.k
// RUN: { %kairo %t.bad.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BAD --implicit-check-not="error [SC116E]"
// BAD: :40:{{[0-9]+}}: error [{{[A-Z]+[0-9]+}}E]:
// Two steps of the chain are different types.
// RUN: sed 's|.*// \[bad\]$||' %s > %t.differ.k
// RUN: { %kairo %t.differ.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIFFER --implicit-check-not="error [SC116E]"
// DIFFER: :41:{{[0-9]+}}: error [SC300E]: 'same<
