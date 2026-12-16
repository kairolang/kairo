// `T(args)` in a bounded body is a call of the constructor requirements the
// bounds declare (interfaces-requirements.mdx, Constructor Requirements):
// `Self` reads as `T`, an interface's own parameter as the bound's argument.
// A construction none of them takes is the error any call gets, SC063E, at
// the construction. Arguments one takes stay accepted, an untyped literal
// among them, and so does a shape two requirements of one bound both ask for.

interface Zero { fn Zero(self) }
interface Sized { fn Sized(self, n: i32) }
interface SizedToo { fn SizedToo(self, n: i32) }
interface Both derives Sized + SizedToo { }
interface Narrow { fn Narrow(self, b: u8) }
interface Twin { fn Twin(self, other: Self, k: i32) }
interface <U> Cloneable { fn Cloneable(self, source: U) }

fn <T impl Zero> ok_none() -> T { return T() }
fn <T impl Sized> ok_int() -> T { return T(7) }
fn <T impl Sized> ok_var(n: i32) -> T { return T(n) }
fn <T impl Narrow> ok_literal() -> T { return T(200) }
fn <T impl Twin> ok_self(a: T) -> T { return T(a, 5) }
fn <C impl Cloneable<i32>> ok_bound_arg(v: i32) -> C { return C(v) }
fn <T impl Both> ok_same_shape(n: i32) -> T { return T(n) }

fn <T impl Sized> bad_string() -> T {
    return T("seven")
}

fn <T impl Sized> bad_bool() -> T {
    return T(true)
}

fn <C impl Cloneable<i32>> bad_bound_arg(s: string) -> C {
    return C(s)
}

fn <T impl Narrow> bad_literal() -> T {
    return T(300)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: bound_ctor_args_checked.k:25:12: error [SC063E]: no matching overload for call to 'T'
// CHECK-NEXT: {{.*}}: note [I900N]: candidate not viable: cannot convert argument of type 'string' to parameter 'n' of type 'i32'
// CHECK: bound_ctor_args_checked.k:29:12: error [SC063E]: no matching overload for call to 'T'
// CHECK-NEXT: {{.*}}: note [I900N]: candidate not viable: cannot convert argument of type 'bool' to parameter 'n' of type 'i32'
// CHECK: bound_ctor_args_checked.k:33:12: error [SC063E]: no matching overload for call to 'C'
// CHECK: bound_ctor_args_checked.k:37:12: error [SC063E]: no matching overload for call to 'T'
