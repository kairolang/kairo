// `offsetof e.f` and `offsetof p->f` are an `unsafe *F` to field `f` of
// that object: a write through it is a write to the field, read back
// through the field. Nothing is read from the object to make it, and an
// unsafe pointer reaches it without an unsafe block, as `&p->f` does. A
// field after a subscript is the element's.

struct Inner { var x: u16; var y: u64 }
struct Rec { var a: u8; var b: u32; var inner: Inner }

fn through(p: *Rec) -> unsafe *u32 {
    return offsetof p->b
}

fn main() -> i32 {
    var r = Rec { a: 1, b: 2, inner: Inner { x: 3, y: 4 } }
    var pb: unsafe *u32 = offsetof r.b
    unsafe { *pb = 20 }
    if r.b != 20 { return 1 }

    var py: unsafe *u64 = offsetof(r.inner.y)
    unsafe { *py = 40 }
    if r.inner.y != 40 { return 2 }

    var q = through(&r)
    unsafe { *q = 21 }
    if r.b != 21 { return 3 }

    var u: unsafe *Rec = unsafe &r
    var ux: unsafe *u16 = offsetof u->inner.x
    unsafe { *ux = 30 }
    if r.inner.x != 30 { return 4 }

    var rs: [Rec; 2] = [Rec { a: 5, b: 6, inner: Inner { x: 7, y: 8 } }, Rec { a: 9, b: 10, inner: Inner { x: 11, y: 12 } }]
    var e1: unsafe *u32 = offsetof rs[1].b
    unsafe { *e1 = 100 }
    if rs[1].b != 100 || rs[0].b != 6 { return 5 }

    // the same address `unsafe &` makes, and a const object's field is const
    if unsafe ((offsetof r.inner) as usize) != unsafe ((unsafe &r.inner) as usize) { return 6 }
    const c = Rec { a: 1, b: 2, inner: Inner { x: 3, y: 4 } }
    var pc: unsafe *const u32 = offsetof c.b
    if unsafe (*pc) != 2 { return 7 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
