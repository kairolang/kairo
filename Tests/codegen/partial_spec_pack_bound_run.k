// The type-level append chain of sema/types/partial_spec_pack_bound.k,
// compiled and run: a partial specialization whose pattern ends with a type
// pack and whose own parameter carries an interface bound. Each step of
// `with_value` is compared with the type written out, over a value sequence
// and a type sequence. The primary has a body here, so its instances, where
// the chain ends, are complete types.
interface Appendable {
    type <T> append
}

struct <...Values> value_sequence {
    type <Value> append = value_sequence<Values..., Value>
}

struct <...Types> type_sequence {
    type <Type> append = type_sequence<Types..., Type>
}

struct <T, V, ...A> subset_impl { }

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

eval step_one: bool = __builtin_is_same<v1, subset_impl<i32, value_sequence<i8, i16>, i64>>()
eval step_two: bool = __builtin_is_same<v2, subset_impl<i32, value_sequence<i8, i16, i64>>>()
eval types:    bool = __builtin_is_same<t1, subset_impl<bool, type_sequence<u8, u16>>>()
eval differ:   bool = __builtin_is_same<v1, v2>()

fn main() -> i32 {
    eval if step_one && step_two && types && !differ {
        return 0
    } else {
        return 1
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
