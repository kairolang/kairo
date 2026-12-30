// A view of a local passed beside a pack expansion to a method that keeps it is
// refused where the parameter it reaches is known: ahead of the expansion
// whatever follows, a default or a pack, and behind two expansions

class Holder {
    pub var s: [const i32;]

    fn Holder(self, s: [const i32;]) {
        self.s = s
    }

    fn first(self, s: [const i32;], k: i32, d: i32 = 0) {
        self.s = s
    }

    fn <...R> ahead(self, s: [const i32;], ...r: R) {
        self.s = s
    }

    fn third(self, k: i32, j: i32, s: [const i32;]) {
        self.s = s
    }

    fn look(self, s: [const i32;], k: i32, d: i32 = 0) -> i32 {
        return s[0] + k + d
    }
}

fn <...X> with_default(@inout h: Holder, ...xs: X) {
    var a = [1, 2, 3]
    h.first(a, xs...)
}

fn <...X> with_pack(@inout h: Holder, ...xs: X) {
    var a = [1, 2, 3]
    h.ahead(a, xs...)
}

fn <...X> behind_two(@inout h: Holder, ...xs: X) {
    var a = [1, 2, 3]
    h.third(xs..., xs..., a)
}

fn <...X> only_read(@inout h: Holder, ...xs: X) -> i32 {
    var a = [1, 2, 3]
    return h.look(a, xs...)
}

static keep: [i32; 3] = [1, 2, 3]

fn main() -> i32 {
    var h = Holder(keep)
    with_default(&h, 5)
    with_pack(&h, 5)
    behind_two(&h, 5)
    return only_read(&h, 5) - 6
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK-DAG: argument_beside_pack_view.k:31:{{[0-9]+}}: error [SC484E]
// CHECK-DAG: argument_beside_pack_view.k:36:{{[0-9]+}}: error [SC484E]
// CHECK-DAG: argument_beside_pack_view.k:41:{{[0-9]+}}: error [SC484E]
