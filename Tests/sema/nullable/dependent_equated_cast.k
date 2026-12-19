// A type that a `requires __builtin_is_same` of the declaration equates with
// another is that type in the body, so `as` judges it as it judges the type it
// is equated with: no bound is asked for the identity. A nullable of such a type
// narrows as a concrete one does, and its cast reads the value. Without the
// clause the parameter is known only by its bounds, and `as` asks them.
// One diagnostic per `bad_*`, none per `ok_*`.

fn <I impl Iterator> ok_narrowed(it: *I) -> i64 requires __builtin_is_same<I::Item, i64>() {
    var x = it->next()
    if x == null {
        return 0
    }

    var y = x as i64
    return y + 1
}

fn <T> ok_plain(v: T) -> i32 requires __builtin_is_same<T, i64>() {
    return v as i32
}

fn <T, I impl Iterator> ok_target_is_param(it: *I) -> T? requires __builtin_is_same<I::Item, T>() {
    var x = it->next()
    if x == null {
        return null
    }

    var y = x as T
    return y
}

fn <I impl Iterator> bad_unequated(it: *I) -> i64 {
    var x = it->next()
    if x == null {
        return 0
    }

    return x as i64
}

fn <T> bad_unproven(v: T?) -> i64 requires __builtin_is_same<T, i64>() {
    return v as i64
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK:     {{.*}}:38:12: error [R051E]: 'as i64' on 'I::Item' needs a bound that declares 'op as' returning 'i64'
// CHECK:     {{.*}}:42:12: error [SC0{{2[79]}}E]:
// CHECK-NOT: error
