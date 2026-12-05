// An `override` whose parameter type differs from the base virtual's
// overrides nothing: SC150E names the parameter and both types, with a note
// at the virtual and, when only nullability or `const` differ, a fix-it to
// the virtual's type. A parameter passed differently keeps its own message,
// another parameter count is SC374E. `*T` and `unsafe *T` are one
// parameter type, so that pair overrides.

class Ctx { var x: i32 }

class Base {
    virtual fn on_null(self, sc: *Ctx) { }
    virtual fn on_const(self, sc: *Ctx) { }
    virtual fn on_safe(self, sc: unsafe *Ctx) { }
    virtual fn on_pass(self, s: string) { }
    virtual fn on_arity(self, sc: *Ctx) { }
    virtual fn on_exact(self, sc: *Ctx, n: i32) { }
    virtual fn op finally(self) { }
}

class D derives Base {
    override fn on_null(self, sc: *Ctx?) { }
    override fn on_const(self, sc: *const Ctx) { }
    override fn on_safe(self, sc: *Ctx) { }
    override fn on_pass(self, const s: string) { }
    override fn on_arity(self, sc: *Ctx, n: i32) { }
    override fn on_exact(self, sc: *Ctx, n: i32) { }
    fn other_name(self, sc: *Ctx?) { }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: override_param_type_mismatch.k:21:5: error [SC150E]: 'on_null' is marked 'override' but overrides nothing: parameter 'sc' is '*Ctx?' and the base method's is '*Ctx'
// CHECK-DAG: fix-it:"{{.*}}override_param_type_mismatch.k":{21:35-21:40}:"*Ctx"
// CHECK-DAG: override_param_type_mismatch.k:11:5: note [I900N]: the base method of that name; an override takes exactly its parameter types
// CHECK-DAG: override_param_type_mismatch.k:22:5: error [SC150E]: 'on_const' is marked 'override' but overrides nothing: parameter 'sc' is '*const Ctx' and the base method's is '*Ctx'
// CHECK-DAG: fix-it:"{{.*}}override_param_type_mismatch.k":{22:36-22:46}:"*Ctx"
// CHECK-DAG: override_param_type_mismatch.k:12:5: note [I900N]: the base method of that name; an override takes exactly its parameter types
// CHECK-DAG: override_param_type_mismatch.k:24:5: error [SC150E]: 'on_pass' is marked 'override' but overrides nothing: one of its parameters is passed differently from the base method's; an override keeps the base's parameter passing
// CHECK-DAG: override_param_type_mismatch.k:25:5: error [SC374E]: 'on_arity' is marked 'override' but overrides nothing: no base of 'D' declares a 'virtual' method 'on_arity' taking 2 parameters
