// A local whose initializer only the instance can type (a duck call in a
// `: type` body) has no type here and did not fail: its uses stay
// unknown, typed per instance, and report nothing. A loop over a value only
// the instance can type is refused (SC116E) after an unrelated error
// earlier in the file too: a failure leaves its own uses errored, never
// typed per instance, so it cannot trip the refusal.

fn take(x: usize) -> usize { return x; }

var Bad = 1 + "s";

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 4; }
    fn vals(self) -> [usize] { return [1, 2]; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn uses(self) -> usize {
        var n = self.dyn()->n();
        var a = n + 1;
        var b = take(n);
        var c = n.size();
        return a;
    }

    pub fn loops(self) -> usize {
        var t: usize = 0;
        for m in self.dyn()->vals() { t += m; }
        return t;
    }
}

// --- lit wiring ---
// RUN: { %kairo -fduck-generics %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: { %kairo -fduck-generics %s --type-check-only --print-sema 2>/dev/null || true; } | %FileCheck %s --check-prefix=SEMA

// DIAG: duck_local_stays_unknown.k:10:11: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: duck_local_stays_unknown.k:30:18: error [SC116E]: a loop over a value only the instance can type is not yet supported
// DIAG-NOT: error [

// SEMA-LABEL: ===== SEMA fid {{[0-9]+}}: {{.*}}duck_local_stays_unknown.k =====
// SEMA: -- expression types --
// SEMA: NamedIdentExpr @ 22:17 : <unknown>
// SEMA: NamedIdentExpr @ 23:22 : <unknown>
// SEMA: NamedIdentExpr @ 24:17 : <unknown>
