// A call that returns its own generic parameter takes a literal at the
// candidates of the literal's own kind: an integer literal competes among the
// integer candidates only, a float literal among the floats. One candidate of
// that kind is called; several are ambiguous, the literal's default type among
// them, as for a bare literal. A cast or a type argument chooses.

fn <T> id(x: T) -> T = x
fn <T> second(a: T, b: T) -> T = b

fn ka(x: i32) -> i32 = 1
fn ka(x: f64) -> i32 = 2

fn kb(x: i32) -> i32 = 1
fn kb(x: i64) -> i32 = 2

fn kc(x: i64) -> i32 = 1
fn kc(x: f64) -> i32 = 2

fn kd(x: i32) -> i32 = 1
fn kd(x: char) -> i32 = 2

fn ke(x: i8) -> i32 = 1
fn ke(x: f64) -> i32 = 2

fn kf(x: f32) -> i32 = 1
fn kf(x: f64) -> i32 = 2

fn kg(x: f16) -> i32 = 1
fn kg(x: f32) -> i32 = 2

fn main() -> i32 {
    var ok1  = ka(id(1))
    var ok2  = ka(id(1.0))
    var ok3  = kc(id(1))
    var ok4  = kc(second(1, 2))
    var ok5  = kd(id(1))
    var ok6  = ke(id(1))
    var ok7  = kf(id(1.5))
    var bad1 = ka(1)
    var bad2 = kb(id(1))
    var bad3 = kb(second(1, 2))
    var bad4 = kg(id(1.5))
    var ok8  = kb(id(1 as i64))
    var ok9  = kb(id(1) as i64)
    var ok10 = kb(id<i64>(1))
    var ok11 = kb(id<i32>(1))
    var ok12 = kb(second<i64>(1, 2))
    var ok13 = kg(id<f32>(1.5))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error [SC064E]" --implicit-check-not="error [SC063E]" --implicit-check-not="error [SC028E]"
// CHECK: generic_literal_kind_overload.k:39:16: error [SC064E]: call to 'ka' is ambiguous: more than one candidate matches at the same rank
// CHECK: generic_literal_kind_overload.k:40:16: error [SC064E]: call to 'kb' is ambiguous: more than one candidate matches at the same rank
// CHECK: note [I900N]: an argument can take the parameter type of each of these candidates: write its type arguments to choose
// CHECK: generic_literal_kind_overload.k:41:16: error [SC064E]: call to 'kb' is ambiguous: more than one candidate matches at the same rank
// CHECK: generic_literal_kind_overload.k:42:16: error [SC064E]: call to 'kg' is ambiguous: more than one candidate matches at the same rank
