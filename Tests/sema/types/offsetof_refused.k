// What `offsetof` refuses. Its field path cannot pass through a pointer in
// the type form, nor through a nullable or an enum payload in either form:
// none of them is at a fixed place in the object (SC001E, with a note at
// the field that holds it). The object form takes the address `&` would,
// so a temporary is refused as `&` refuses it (SC069E), and through an
// unsafe pointer it needs no unsafe block, as `&p->f` does not. A field the
// type does not have is the ordinary member miss.

struct Inner { var x: u32 }
enum Shape { Circle { r: f64 }, Square { side: f64 } }
struct Holder {
    var ptr: *Inner
    var opt: Inner?
    var shape: Shape
    var inner: Inner
}

struct Plain { var inner: Inner }

fn make() -> Plain { return Plain { inner: Inner { x: 1 } } }

fn type_form() {
    var a = offsetof Holder.ptr->x
    var b = offsetof Holder.opt.x
    var c = offsetof Holder.shape.r
    var d = offsetof Holder.nope
    var ok = offsetof Holder.inner.x
}

fn object_form(h: Holder, raw: unsafe *Holder) {
    var e = offsetof h.opt.x
    var f = offsetof make().inner
    var g: unsafe *u32 = offsetof raw->inner.x
    var i: unsafe *u32 = offsetof h.ptr->x
    var j: *u32 = offsetof h.inner.x
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-DAG: offsetof_refused.k:23:32: error [SC001E]: 'offsetof' cannot pass through '*Inner': it is not at a fixed place in the object
// DIAG-DAG: offsetof_refused.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: 'ptr' is declared here
// DIAG-DAG: offsetof_refused.k:24:32: error [SC001E]: 'offsetof' cannot pass through 'Inner?': it is not at a fixed place in the object
// DIAG-DAG: offsetof_refused.k:25:34: error [SC001E]: 'offsetof' cannot pass through 'Shape': it is not at a fixed place in the object
// DIAG-DAG: offsetof_refused.k:26:29: error [R025E]: no member named 'nope' in 'Holder'
// DIAG-DAG: offsetof_refused.k:31:27: error [SC001E]: 'offsetof' cannot pass through 'Inner?': it is not at a fixed place in the object
// DIAG-DAG: offsetof_refused.k:32:22: error [SC069E]: cannot take the address of a temporary
// DIAG-DAG: offsetof_refused.k:35:19: error [SC028E]: cannot convert 'unsafe *u32' to '*u32'
// DIAG-NOT: {{I0[0-9]+}}
//
// The forms that are fine say nothing: a field of a field in the type form,
// a field through an unsafe pointer outside any unsafe block, and a field
// through a pointer in the object form.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=CLEAN
// CLEAN-NOT: offsetof_refused.k:27:
// CLEAN-NOT: offsetof_refused.k:33:
// CLEAN-NOT: offsetof_refused.k:34:
