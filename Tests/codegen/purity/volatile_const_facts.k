// The initializer of a `const` volatile proves neither that a cast of it gives
// a value of a closed enum, which keeps its run-time test, nor that a constant
// copied from it is a nonzero divisor. A `@pure` function that divides by the
// copy can crash, so it does not get the attribute that lets the backend drop
// a call.
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s

const RAW:   volatile i32 = 4
const COPY:  i32          = RAW
const PLAIN: i32          = 4

enum Mode derives i32 {
    Slow = 4,
    Fast = 9,
}

fn to_mode() -> Mode {
    return RAW as Mode
}

fn to_mode_plain() -> Mode {
    return PLAIN as Mode
}

@pure
fn scaled(x: i32) -> i32 {
    return x / COPY
}

@pure
fn scaled_plain(x: i32) -> i32 {
    return x / PLAIN
}

fn main() -> i32 {
    return to_mode() as i32 + to_mode_plain() as i32 + scaled(8) + scaled_plain(
        8,
    )
}

// CHECK: CODEGEN C++: {{.*}}volatile_const_facts.k
// CHECK: ::Mode to_mode() noexcept {
// CHECK: unwrap_failed
// CHECK: ::Mode to_mode_plain() noexcept {
// CHECK-NOT: unwrap_failed
// CHECK: {{^ *}}signed int scaled(signed int x) noexcept {
// CHECK: {{^ *}}__attribute((pure)) signed int scaled_plain(signed int x) noexcept {
