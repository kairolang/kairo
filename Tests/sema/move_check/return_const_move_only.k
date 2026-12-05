// `return x` is a transfer by value out of the function. A `const` binding
// is never moved from, so returning one whose type only moves is SC182E,
// as for `var w = x` of the same binding; `x.copy()` is offered where the
// type has a `copy` method. A const value of a copyable type, an explicit
// `x.copy()` and a non-const local return as before.

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) {
        self.id = id
    }

    @move fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

fn const_vec_param(const v: [i32]) -> [i32] {
    return v
}

fn const_string_vec_local() -> [string] {
    const s: [string] = ["a"]
    return s
}

fn const_class_param(const t: Tok) -> Tok {
    return t
}

fn const_int_param(const n: i32) -> i32 {
    return n
}

fn explicit_copy(const v: [i32]) -> [i32] {
    return v.copy()
}

fn var_local() -> [i32] {
    var v: [i32] = [1, 2]
    return v
}

fn by_value_param(t: Tok) -> Tok {
    return t
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: return_const_move_only.k:20:12: error [SC182E]: cannot copy a value of type '[i32]'
// CHECK: return_const_move_only.k:20:12: note [I900N]: 'v' is const, so the transfer out of the function cannot move it
// CHECK: return_const_move_only.k:20:13: note [I900N]: '[i32]' has a 'copy' method: write 'v.copy()' for an explicit copy
// CHECK: fix-it:"{{.*}}return_const_move_only.k":{20:13-20:13}:".copy()"
// CHECK: return_const_move_only.k:25:12: error [SC182E]: cannot copy a value of type '[string]'
// CHECK: return_const_move_only.k:25:12: note [I900N]: 's' is const, so the transfer out of the function cannot move it
// CHECK: return_const_move_only.k:25:13: note [I900N]: '[string]' has a 'copy' method: write 's.copy()' for an explicit copy
// CHECK: return_const_move_only.k:29:12: error [SC182E]: cannot copy a value of type 'Tok'
// CHECK: return_const_move_only.k:29:12: note [I900N]: 't' is const, so the transfer out of the function cannot move it
