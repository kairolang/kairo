// A member template that calls itself on an ever larger receiver:
// `Holder<T>::grow<K>` names `Holder<Two<T, K>>`, which takes both the
// receiver's argument and the member's own. The chain ends at
// --cmax-generic-depth with an error at the use that started it; the member's
// instance, `grow<i32>`, is the same one at every step.

struct <A, B> Two {
    var a: A
    var b: B
}

class <T> Holder {
    pub fn Holder(self) { }

    pub fn <K> grow(self, k: K) {
        var n = Holder<Two<T, K>>()
        n.grow(k)
    }
}

fn main() {
    var h = Holder<i64>()
    h.grow(1)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: member_template_depth.k:23:{{[0-9]+}}: error [SC160E]: instantiation depth exceeds 128:
// CHECK-NOT: error
