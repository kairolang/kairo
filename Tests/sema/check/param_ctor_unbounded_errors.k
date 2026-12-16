// `T(args)` in a generic body builds a T through a constructor some bound of
// T declares. With no such bound it is an error at the definition, as `T{}`
// is: the built-in `Default` declares a static, not a constructor. A branch
// that a test of T guards is each instance's, and a bound that declares the
// constructor grants it.

interface Make {
    fn Make(self)
}

interface Named {
    fn name(const self) -> i32
}

class Base {
    pub fn Base(self) { }
}

fn <T> none() -> T { return T() }
fn <T> one(n: i32) -> T { return T(n) }
fn <T impl Default> dflt() -> T { return T() }
fn <T impl Default> dflt_args() -> T { return T(1, 2) }
fn <T impl Named> other() -> T { return T() }
fn <T derives Base> derived() -> T { return T() }
fn <T, ...U> pack(...args: U) -> T { return T(args...) }
fn <T> placed() -> *T { return @create T() }

class <T> Holder {
    pub var v: T = T()
}

fn <T impl Make> ok_make() -> T { return T() }
fn <T impl Default> ok_default() -> T { return T::make_default() }
fn <T> ok_bound_branch(x: T) -> i32 {
    eval if T impl Make {
        var t = T()
        return 1
    }

    return 0
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: param_ctor_unbounded_errors.k:19:29: error [R051E]: building 'T' needs a bound that declares a constructor taking no arguments
// CHECK: param_ctor_unbounded_errors.k:20:34: error [R051E]: building 'T' needs a bound that declares a constructor taking these arguments
// CHECK: param_ctor_unbounded_errors.k:21:42: error [R025E]: building 'T' needs a bound that declares a constructor taking no arguments; none of the bounds of 'T' does
// CHECK: param_ctor_unbounded_errors.k:22:47: error [R025E]: building 'T' needs a bound that declares a constructor taking these arguments; none of the bounds of 'T' does
// CHECK: param_ctor_unbounded_errors.k:23:41: error [R025E]: building 'T' needs a bound
// CHECK: param_ctor_unbounded_errors.k:24:45: error [R025E]: building 'T' needs a bound
// CHECK: param_ctor_unbounded_errors.k:25:45: error [R051E]: building 'T' needs a bound
// CHECK: param_ctor_unbounded_errors.k:26:40: error [R051E]: building 'T' needs a bound
// CHECK: param_ctor_unbounded_errors.k:29:20: error [R051E]: building 'T' needs a bound
