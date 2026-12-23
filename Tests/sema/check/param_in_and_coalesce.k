// `x in xs` is an operator of `xs`, so on a value of an opaque parameter
// `T` it needs a bound that declares `op in`, as every other operator on a
// `T` does. `x ?? y` tests `x` for null and no type declares it, so no bound
// can grant it: a `T` is never null, whatever it is instantiated with. A
// `T?` on the left, or a bound that declares `op in`, is accepted, and a
// left side that is some other type that is never null is SC065W, as in
// code that is not generic.

interface Holds { fn op in(const self, x: i32) -> bool }
interface Sized { fn count(const self) -> i32 }
class <T> Pair { var v: T }

fn <T> has(a: i32, b: T) -> bool = a in b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:36: error [R051E]: 'in' on 'T' needs a bound that declares 'op in'
// CHECK: param_in_and_coalesce.k:[[@LINE-2]]:5: note [R051N]: 'T' is declared with no bound

fn <T> both(a: T, b: T) -> bool = a in b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:35: error [R051E]: 'in' on 'T' needs a bound that declares 'op in'

fn <T impl Sized> bounded(a: i32, b: T) -> bool = a in b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:51: error [R025E]: 'in' on 'T' needs a bound that declares 'op in'; none of the bounds of 'T' does

fn <T> pointee(a: T, b: *T) -> bool = a in b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:39: error [SC066E]: 'in' needs an 'op in' on

fn <T> orelse(a: T, b: T) -> T = a ?? b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:34: error [SC066E]: 'a' is not nullable; '??' tests a nullable, and 'T' is never null
// CHECK: param_in_and_coalesce.k:[[@LINE-2]]:15: note [

fn <T impl Sized> borelse(a: T, b: T) -> T = a ?? b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:46: error [SC066E]: 'a' is not nullable; '??' tests a nullable, and 'T' is never null

fn <T> pointers(a: *T, b: *T) -> *T = a ?? b
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC065W]:

fn <T> records(a: Pair<T>, b: Pair<T>) { var c = a ?? b }
// CHECK: param_in_and_coalesce.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC065W]:

fn <T impl Holds> fine(a: i32, b: T) -> bool = a in b
fn <T> nullable(a: T?, b: T) -> T = a ?? b

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
