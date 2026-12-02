// A local whose initializer failed has no type, and every use of it is
// errored, not left for an instance to type: the initializer's error is
// the only one, and nothing reads the uses as typed per instance (a range
// with such a bound is no "bound typed only per instance"). The same holds
// for a global, for the binders of a loop or a destructuring of a failed
// value, and for a call of a function whose inferred return failed.

fn take(x: i32) -> i32 { return x; }

class Box {
    fn get(self) -> i32 { return 1; }
}

var G = 2 + "t";

fn main() -> i32 {
    var x = 1 + "s";
    var y = x + 2;
    var z = take(x);
    for i in x { }
    var w = x.get();
    var g = G;
    for k in take("s") {
        var q = k + 1;
    }

    var r = 0..x;
    var (a, b) = x;
    var c = a + 1;
    for j in bad() { }
    var e = 0..bad();
    return 0;
}

fn bad() = 3 + "u"

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: { %kairo %s --type-check-only --print-sema 2>/dev/null || true; } | %FileCheck %s --check-prefix=SEMA

// DIAG: errored_local_uses_poisoned.k:14:9: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: errored_local_uses_poisoned.k:17:13: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: errored_local_uses_poisoned.k:23:14: error [SC063E]: no matching overload for call to 'take'
// DIAG-NOT: error [
// DIAG: errored_local_uses_poisoned.k:35:12: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG-NOT: error [

// SEMA-LABEL: ===== SEMA fid {{[0-9]+}}: {{.*}}errored_local_uses_poisoned.k =====
// SEMA: -- expression types --
// SEMA: NamedIdentExpr @ 18:13 : <ERROR>
// SEMA: NamedIdentExpr @ 19:18 : <ERROR>
// SEMA: NamedIdentExpr @ 20:14 : <ERROR>
// SEMA: ChainExpr @ 21:13 : <ERROR>
// SEMA: NamedIdentExpr @ 21:13 : <ERROR>
// SEMA: NamedIdentExpr @ 22:13 : <ERROR>
// SEMA: NamedIdentExpr @ 24:17 : <ERROR>
// SEMA: RangeExpr @ 27:13 : <ERROR>
// SEMA: NamedIdentExpr @ 27:16 : <ERROR>
// SEMA: NamedIdentExpr @ 28:18 : <ERROR>
// SEMA: NamedIdentExpr @ 29:13 : <ERROR>
// SEMA: CallExpr @ 30:14 : <ERROR>
// SEMA: RangeExpr @ 31:13 : <ERROR>
// SEMA: CallExpr @ 31:16 : <ERROR>
// SEMA-NOT: <unknown>
// SEMA: -- inferred decls --
