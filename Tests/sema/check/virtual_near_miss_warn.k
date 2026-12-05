// A method with a base virtual's name and parameter count, written without
// `override`, whose parameter types differ from the virtual's only in pointer
// nullability or `const` is a second overload: a call through the base still
// runs the base's method. SC278W, a note at the virtual and a fix-it to its
// parameter types, through any depth of bases. Silent: a by-value record
// against a `const` record (no pointer differs), another parameter count,
// `@no_warn(SC278W)`, and a method that does override (`*T` over
// `unsafe *T`). With `override` written the pair is SC150E, as before.

class Ctx { var x: i32 }
class Rec { var y: i32 }

class Base {
    virtual fn nullable(self, c: *Ctx) -> i32 { return 1 }
    virtual fn konst(self, c: *Ctx) -> i32 { return 1 }
    virtual fn rec(self, r: Rec) -> i32 { return 1 }
    virtual fn deep(self, c: *Ctx) -> i32 { return 1 }
    virtual fn kw(self, c: *Ctx) -> i32 { return 1 }
    virtual fn quiet(self, c: *Ctx) -> i32 { return 1 }
    virtual fn arity(self, c: *Ctx) -> i32 { return 1 }
    virtual fn exact(self, c: unsafe *Ctx) -> i32 { return 1 }
    virtual fn op finally(self) { }
}

class D derives Base {
    fn nullable(self, c: *Ctx?) -> i32 { return 2 }
    fn konst(self, c: *const Ctx) -> i32 { return 2 }
    fn rec(self, const r: Rec) -> i32 { return 2 }
    override fn kw(self, c: *Ctx?) -> i32 { return 2 }
    @no_warn(SC278W)
    fn quiet(self, c: *Ctx?) -> i32 { return 2 }
    fn arity(self, c: *Ctx?, k: i32) -> i32 { return 2 }
    fn exact(self, c: *Ctx) -> i32 { return 2 }
}

class Mid derives Base { }

class Deep derives Mid {
    fn deep(self, c: *Ctx?) -> i32 { return 3 }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      .k:26:8: warning [SC278W]: 'D::nullable' does not override the virtual 'Base::nullable': the parameter types differ in pointer nullability or 'const', so a call through 'Base' still runs 'Base::nullable'
// DIAG-NEXT: fix-it:"{{.*}}":{26:26-26:31}:"*Ctx"
// DIAG-NEXT: .k:14:16: note [SC278N]: the virtual method; to override it, take exactly its parameters
// DIAG:      .k:27:8: warning [SC278W]: 'D::konst' does not override the virtual 'Base::konst'
// DIAG-NEXT: fix-it:"{{.*}}":{27:23-27:33}:"*Ctx"
// DIAG-NEXT: .k:15:16: note [SC278N]: the virtual method
// DIAG-NOT:  'D::rec'
// DIAG:      .k:29:{{[0-9]+}}: error [SC150E]: {{.*}}overrides nothing
// DIAG-NOT:  SC278W
// DIAG:      .k:39:8: warning [SC278W]: 'Deep::deep' does not override the virtual 'Base::deep'
// DIAG-NEXT: fix-it:"{{.*}}":{39:22-39:27}:"*Ctx"
// DIAG-NEXT: .k:17:16: note [SC278N]: the virtual method
// DIAG-NOT:  SC278W
