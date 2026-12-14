// Where a runtime array is no value it says so, not that its length is no
// constant: a pointer to one has no length (SC415E), and a tuple, nullable
// or container cannot hold one (SC416E). A returned one is in
// runtime_array_return.k: these errors stop Sema before typing.
fn main() -> i32 {
    var n: usize = 3
    var p: *[i32; n]
    var t: (i32, [i32; n])
    var o: [i32; n]?
    var v: [[i32; n]]
    var m: {i32: [i32; n]}
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_array_not_value.k:7:12: error [SC415E]: a pointer to a runtime-sized array has no length; take a slice
// CHECK-DAG: fix-it:"{{.*}}runtime_array_not_value.k":{7:12-7:21}:"[i32;]"
// CHECK-DAG: runtime_array_not_value.k:8:18: error [SC416E]: '[i32; n]' is a runtime-sized array, which is not a value; it cannot be held in '(i32, [i32; n])'
// CHECK-DAG: runtime_array_not_value.k:9:12: error [SC416E]: '[i32; n]' is a runtime-sized array, which is not a value; it cannot be held in '[i32; n]?'
// CHECK-DAG: runtime_array_not_value.k:10:13: error [SC416E]: '[i32; n]' is a runtime-sized array, which is not a value; it cannot be held in '{{\[\[}}i32; n]]'
// CHECK-DAG: runtime_array_not_value.k:11:18: error [SC416E]: '[i32; n]' is a runtime-sized array, which is not a value; it cannot be held in '{i32: [i32; n]}'
// RUN: %kairo --explain SC415E | %FileCheck %s --check-prefix=PTR
// PTR: a pointer to a runtime array has no length
// RUN: %kairo --explain SC416E | %FileCheck %s --check-prefix=VAL
// VAL: a runtime array is not a value
