// A field of a `@packed` or `@pack(N)` record is aligned to the record's
// cap, or to its own `@align`, so a reference to one whose type needs more
// claims an alignment it does not have: `&s.f`, `const &s.f` and an `@inout`
// argument's marker are refused, and so are the same through a field of a
// field, an element of a fixed array field and `self`. Reading, assigning,
// a copy, a field the cap does not hurt, a pointee reached through `->` and
// a raw `unsafe &s.f` or `offsetof s.f` are not.

struct Inner { var x: u8; var y: u32 }
struct Wide { var a: u8; var b: u64 }

@packed struct P { var a: u8; var v: u64; var w: u8 }
@pack(4) struct Q { var a: u8; var v: u64; var h: u16; var u: u32 }
@packed struct Outer { var a: u8; var inner: Inner; var buf: [u32; 4]; var f: f64 }
@packed struct Lanes { var a: u8; var v: __builtin_i32x4 }
@packed struct Link { var pad: u8; var w: *Wide }
@packed struct Raised { var a: u8; @align(8) var b: u64; @align(2) var c: u64 }

@packed struct M { var a: u8; var v: u64 }

extend M {
    fn peek(self) -> u64 {
        var *r = &self.v
        return *r
    }
}

fn bump(@inout x: u64) { x += 1 }

fn bump_lanes(@inout x: __builtin_i32x4) { x = x + x }

fn take(x: u64) -> u64 { return x }

fn main() -> i32 {
    var p = P { a: 1, v: 2, w: 3 }
    var *r0 = &p.v
    bump(&p.v)
    var *c0 = const &p.v
    var *a0 = &p.a
    var *w0 = &p.w
    var unsafe *u0 = unsafe &p.v
    var unsafe *o0 = offsetof p.v
    p.v = take(p.v)
    p.v += 1
    var local = p.v
    bump(&local)
    p.v = local
    var *pp = &p
    var *r1 = &pp->v

    var q = Q { a: 1, v: 2, h: 3, u: 4 }
    bump(&q.v)
    var *qh = &q.h
    var *qu = &q.u

    var o = Outer()
    var *o1 = &o.inner
    var *o2 = &o.inner.y
    var *o3 = &o.inner.x
    var *o4 = &o.buf[1]
    var *o5 = &o.f

    var l = Lanes()
    bump_lanes(&l.v)

    var wd = Wide { a: 1, b: 2 }
    var lk = Link { pad: 0, w: &wd }
    var *k0 = &lk.w->b
    var **k1 = &lk.w

    var rs = Raised { a: 1, b: 2, c: 3 }
    var *rb = &rs.b
    var *rc = &rs.c

    var m = M { a: 1, v: 2 }
    return (m.peek() as i32) + (take(p.v) as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_pack_address.k:23:18: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'M', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:36:15: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:37:10: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:38:15: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:49:15: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:52:10: error [SC497E]: 'v' is aligned to 4 in the '@pack(4)' record 'Q', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:57:15: error [SC497E]: 'inner' is aligned to 1 in the '@packed' record 'Outer', but '{{.*}}' needs 4: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:58:15: error [SC497E]: 'inner' is aligned to 1 in the '@packed' record 'Outer', but '{{.*}}' needs 4: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:60:15: error [SC497E]: 'buf' is aligned to 1 in the '@packed' record 'Outer', but '{{.*}}' needs 4: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:61:15: error [SC497E]: 'f' is aligned to 1 in the '@packed' record 'Outer', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:64:16: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'Lanes', but '{{.*}}' needs 16: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:69:16: error [SC497E]: 'w' is aligned to 1 in the '@packed' record 'Link', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
// CHECK: layout_pack_address.k:73:15: error [SC497E]: 'c' is aligned to 2 in the '@packed' record 'Raised', but '{{.*}}' needs 8: a reference to it would claim an alignment it does not have
