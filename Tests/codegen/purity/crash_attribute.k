// `[[gnu::const]]` and `[[gnu::pure]]` let clang drop a call or move it, and
// a crash with it, so a function that can crash is spelled with neither. A
// divisor that is a constant other than zero, an index proven in range and
// arithmetic that wraps cannot crash and keep the attribute.

eval SEVEN: i32 = 7

fn half(x: i32) -> i32 {
    return x / 2
}

fn mod_seven(x: i32) -> i32 {
    return x % 7
}

fn by_name(x: i32) -> i32 {
    return x / SEVEN
}

fn by_minus_one(x: i32) -> i32 {
    return x / -1
}

fn by_cast(x: i64) -> i64 {
    return x / (4 as i64)
}

fn by_size(x: usize) -> usize {
    return x / sizeof i32
}

fn halve(x: i32) -> i32 {
    var r = x
    r /= 2
    return r
}

fn wraps(a: i32, b: i32) -> i32 {
    return ((a + b) * (a - b)) << b
}

fn quotient(a: f64, b: f64) -> f64 {
    return a / b
}

fn second(const a: [i32; 3]) -> i32 {
    return a[1]
}

fn total(const a: [i32; 3]) -> i32 {
    var s = 0
    for i in 0..3 {
        s += a[i]
    }

    return s
}

fn sum_to(n: i32) -> i32 {
    var s = 0
    for i in 0..n {
        s += i
    }

    return s
}

fn raw_at(p: unsafe *const i32, i: usize) -> i32 {
    return unsafe p[i]
}

fn calls_half(x: i32) -> i32 {
    return half(x) + 1
}

fn w_half(x: i32) const -> i32 {
    return x / 2
}

fn no_div(a: i32, b: i32) -> i32 {
    return a / b
}

fn no_rem(a: i32, b: i32) -> i32 {
    return a % b
}

fn no_div_eq(a: i32, b: i32) -> i32 {
    var r = a
    r /= b
    return r
}

fn no_guarded(a: i32, b: i32) -> i32 {
    if b == 0 {
        return 0
    }

    return a / b
}

fn no_at(const a: [i32; 3], i: usize) -> i32 {
    return a[i]
}

fn no_past(const a: [i32; 3]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += a[i]
    }

    return s
}

fn no_store(i: usize) -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    a[i] = 4
    return a[0]
}

fn no_lane(v: __builtin_i32x4, i: usize) -> i32 {
    return v[i]
}

fn no_length(n: usize, const a: [i32; n]) -> i32 {
    return 1
}

fn no_size(n: i32) -> usize {
    return sizeof [i32; n]
}

fn no_calls(a: i32, b: i32) -> i32 {
    return no_div(a, b) + 1
}

fn no_w_div(a: i32, b: i32) const -> i32 {
    return a / b
}

@pure fn no_w_at(const a: [i32; 3], i: usize) -> i32 {
    return a[i]
}

fn no_w_calls(a: i32, b: i32) const -> i32 {
    return no_w_div(a, b)
}

fn no_w_local(n: usize) const -> i32 {
    var a: [i32; n]
    return 1
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=YES
// YES-DAG: ((const)) signed int half(
// YES-DAG: ((const)) signed int mod_seven(
// YES-DAG: ((const)) signed int by_name(
// YES-DAG: ((const)) signed int by_minus_one(
// YES-DAG: ((const)) signed long{{( long)?}} by_cast(
// YES-DAG: ((const)) decltype(sizeof(0)) by_size(
// YES-DAG: ((const)) signed int halve(
// YES-DAG: ((const)) signed int wraps(
// YES-DAG: ((const)) double quotient(
// YES-DAG: ((pure)) signed int second(
// YES-DAG: ((pure)) signed int total(
// YES-DAG: ((const)) signed int sum_to(
// YES-DAG: ((pure)) signed int raw_at(
// YES-DAG: ((const)) signed int calls_half(
// YES-DAG: ((const)) signed int w_half(

// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NO
// NO-NOT: (({{const|pure}})) {{.*}}{{[: ]}}no_
// NO: main(
// NO-NOT: (({{const|pure}})) {{.*}}{{[: ]}}no_
