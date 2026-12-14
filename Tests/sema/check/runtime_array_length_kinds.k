// A fixed and a runtime array bind only through `as`, in either
// direction: as an argument or an initializer. The error offers the
// `as`, which checks the length and throws on a mismatch; the runtime
// target is spelled as written. Assigning to either array stays its own
// rule: a fixed array is not assignable, a runtime array not copyable.
@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn f(const a: [i32; 3]) { }

fn main() -> i32 {
    var n = len_of(3)
    var w: [i32; n]
    f(w)
    var fixed: [i32; 3] = w
    var r: [i32; n] = fixed
    fixed = w
    w = fixed
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_length_kinds.k:16:5: error [SC414E]: 'w' is '[i32; runtime]' and the target is '[i32; 3]': convert with 'w as [i32; 3]', which throws on a length mismatch
// CHECK: fix-it:"{{.*}}runtime_array_length_kinds.k":{16:8-16:8}:" as [i32; 3]"
// CHECK: runtime_array_length_kinds.k:17:27: error [SC414E]: 'w' is '[i32; runtime]' and the target is '[i32; 3]': convert with 'w as [i32; 3]', which throws on a length mismatch
// CHECK: fix-it:"{{.*}}runtime_array_length_kinds.k":{17:28-17:28}:" as [i32; 3]"
// CHECK: runtime_array_length_kinds.k:18:23: error [SC414E]: 'fixed' is '[i32; 3]' and the target is '[i32; n]': convert with 'fixed as [i32; n]', which throws on a length mismatch
// CHECK: fix-it:"{{.*}}runtime_array_length_kinds.k":{18:28-18:28}:" as [i32; n]"
// CHECK: runtime_array_length_kinds.k:19:5: error [SC071E]: an array is not assignable; assign its elements, or go through a slice
// CHECK: runtime_array_length_kinds.k:20:9: error [SC083E]: '[i32; runtime]' is not copyable
// RUN: %kairo --explain SC414E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: a fixed array and a runtime array convert only with 'as'
