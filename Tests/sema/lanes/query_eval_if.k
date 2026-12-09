// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A lane query is a type fact a declaration-scope `eval if` reads:
// on a concrete type it decides the branch, as `sizeof` and `alignof` of a
// lane type do; on a type parameter it is SC132E, one answer per instance.

eval if __builtin_simd_lane_count<__builtin_f32x8>() == 8 && __builtin_simd_is_mask<__builtin_m32x4>() && !__builtin_simd_is_vector<i32>() && sizeof __builtin_f32x8 == 32 && alignof __builtin_f32x4 == 16 {
    fn picked() -> i32 {
        return 1
    }
} else {
    fn not_picked() -> i32 {
        return 2
    }
}

fn use_it() -> i32 {
    return picked()
}

struct <V> Wide {
    eval if __builtin_simd_lane_count<V>() == 4 {
        var x: i32
    }
}

// --- lit wiring ---
// CHECK: query_eval_if.k:22:13: error [SC132E]: a declaration-scope 'eval if' cannot depend on a type parameter; select a type instead
// CHECK: query_eval_if.k:21:12: note [SC132N]: declare 'struct <V> Wide<V> requires <condition>' once per member set: each a partial specialization of 'Wide' whose body holds that set
