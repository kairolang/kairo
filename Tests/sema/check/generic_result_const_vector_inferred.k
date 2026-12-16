// `var v = to_vector(arr[0..])` has no written type for the SC028E that names the deduced
// const: E is `const i32`, so v would be a growable array of const elements, which the
// backend cannot build. It is reported at the initializer with the same note.

fn <E impl Copyable> to_vector(s: [E;]) -> [E] {
    var out: [E]
    for var i: usize = 0; i < s.size(); i += 1 {
        out.push(s[i])
    }

    return out
}

fn <E impl Copyable> to_vector_any(s: [const E;]) -> [E] {
    var out: [E]
    for var i: usize = 0; i < s.size(); i += 1 {
        out.push(s[i])
    }

    return out
}

fn inferred() {
    var arr: [i32; 3] = [1, 2, 3]
    var v             = to_vector(arr[0..])
}

var global_arr: [i32; 2] = [4, 5]
var global_v             = to_vector(global_arr[0..])

fn fine() -> usize {
    var arr: [i32; 3] = [1, 2, 3]
    var a             = to_vector_any(arr[0..])
    var b             = to_vector(arr)
    return a.size() + b.size()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.diag
// RUN: %FileCheck %s --check-prefix=DIAG < %t.diag
// DIAG:      generic_result_const_vector_inferred.k:25:{{[0-9]+}}: error [SC001E]: '[const i32]' is a growable array of const elements, which cannot be built
// DIAG-NEXT: generic_result_const_vector_inferred.k:25:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'
// DIAG:      generic_result_const_vector_inferred.k:29:{{[0-9]+}}: error [SC001E]: '[const i32]' is a growable array of const elements, which cannot be built
// DIAG-NEXT: generic_result_const_vector_inferred.k:29:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'
// DIAG-NOT:  error
