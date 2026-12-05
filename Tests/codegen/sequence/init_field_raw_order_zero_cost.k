// An initializer built field by field in the order written costs nothing
// at -O2 over one built whole: the flags and guards that destroy the
// fields built so far on a path that leaves mid-build fold away, so each
// function below is straight-line code with no stack slot, no call and no
// trace of the build's helpers, the same as the declaration-order form of
// it (`plain`). `left` keeps a branch per field value that can leave, and
// destroys on each exactly the fields built by then.

var live: i32 = 0

class Cnt {
    pub var id: i32 = 0
    fn Cnt(self) { }
    fn Cnt(self, id: i32) { self.id = id; live += 1 }
    @copy fn Cnt(self, const other: Self) = delete
    @move fn Cnt(self, other: Self) = delete
    fn op finally(self) {
        if self.id > 0 { live -= 1 }
        self.id = 0
    }
}

struct Oops { var code: i32 }

fn may(x: i32) panic(Oops) -> i32 {
    if x < 0 { panic Oops { code: x } }
    return x
}

// Declared n, p, q; written q, p, n below except in `plain`.
struct Two { var n: i32; var p: Cnt; var q: Cnt }

fn show(const t: Two) -> i32 {
    return t.n + t.p.id + t.q.id
}

fn plain(a: i32, b: i32, c: i32) -> i32 {
    var t = Two { n: c, p: Cnt(b), q: Cnt(a) }
    return t.n + t.p.id + t.q.id
}

fn built(a: i32, b: i32, c: i32) -> i32 {
    var t = Two { q: Cnt(a), p: Cnt(b), n: c }
    return t.n + t.p.id + t.q.id
}

fn left(a: i32, b: i32, c: i32) panic(Oops) -> i32 {
    var t = Two { q: Cnt(a), p: Cnt(may(b)), n: may(c) }
    return t.n + t.p.id + t.q.id
}

fn lent(a: i32, b: i32, c: i32) -> i32 {
    return show(Two { q: Cnt(a), p: Cnt(b), n: c })
}

fn main() -> i32 {
    var r = plain(1, 2, 3) + built(1, 2, 3) + lent(1, 2, 3)
    try { r += left(1, 2, 3) } catch e: Oops { r = e.code }
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=IR < %t.d/init_field_raw_order_zero_cost.ll
// RUN: %FileCheck %s --check-prefix=MOD < %t.d/init_field_raw_order_zero_cost.ll
//
// IR-LABEL: define {{.*}}@_ZN{{[0-9]+}}init_field_raw_order_zero_cost5plainEiii(
// IR-NOT: alloca
// IR-NOT: call
// IR: ret i32
// IR-LABEL: define {{.*}}@_ZN{{[0-9]+}}init_field_raw_order_zero_cost5builtEiii(
// IR-NOT: alloca
// IR-NOT: call
// IR-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_ur
// IR: ret i32
// IR-LABEL: define {{.*}}@_ZN{{[0-9]+}}init_field_raw_order_zero_cost4leftEiii(
// IR-NOT: alloca
// IR-NOT: call
// IR-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_ur
// IR: ret {
// IR-LABEL: define {{.*}}@_ZN{{[0-9]+}}init_field_raw_order_zero_cost4lentEiii(
// IR-NOT: alloca
// IR-NOT: call
// IR-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_ur
// IR: ret i32
//
// No guard, hold or drop helper is left anywhere in the module. A helper
// left over is a symbol or a type; the inliner names the block after an
// inlined call for its callee (`_ZN11__kairo_urgD1Ev.exit`), and that block
// name is all a folded guard leaves.
// MOD-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_urg
// MOD-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_urh
// MOD-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_ur_drop
