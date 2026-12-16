// A method called on a field of a `@packed` or `@pack(N)` record gets the
// field as `self` by reference, `const self` too, so the field must be
// aligned as its type needs, as for `&s.f` (layout_pack_address.k). The same
// holds for an operator whose `self` is the field: a member operator, and an
// extension one that is not `const self` (a `const self` one reads a copy).
// A copy, a field the cap does not hurt, a static field and a method called
// through `->` are not refused.

struct Cell { var n: u32 }

struct Acc {
    var n: u32

    fn op * (const self, o: u32) -> u32 {
        return self.n * o
    }

    fn op ^= (self, o: u32) {
        self.n ^= o
    }
}

extend u64 {
    fn bump(self) {
        self += 1
    }

    fn next(const self) -> u64 {
        return self + 1
    }
}

extend u32 {
    fn bump32(self) {
        self += 1
    }
}

extend u8 {
    fn bump8(self) {
        self += 1
    }
}

extend Cell {
    fn tick(self) {
        self.n += 1
    }

    fn get(const self) -> u32 {
        return self.n
    }

    fn op + (self, o: u32) -> u32 {
        return self.n + o
    }

    fn op - (const self, o: u32) -> u32 {
        return self.n - o
    }
}

@packed struct P { var a: u8; var v: u64; var w: u8; var arr: [u64; 2] }
@pack(4) struct Q { var a: u8; var v: u64; var u: u32 }
@packed struct H { var a: u8; var cell: Cell; var acc: Acc; var cp: *Cell }
@packed struct S { var a: u8; static count: u64 = 0 }

fn main() -> i32 {
    var p = P { a: 1, v: 2, w: 3, arr: [1, 2] }
    p.v.bump()
    var n = p.v.next()
    p.w.bump8()
    var t = p.v
    t.bump()
    p.v = t
    p.arr[1].bump()

    var q = Q { a: 1, v: 2, u: 3 }
    q.u.bump32()
    q.v.bump()

    var c = Cell { n: 1 }
    var h = H { a: 1, cell: Cell { n: 1 }, acc: Acc { n: 2 }, cp: &c }
    h.cell.tick()
    var g = h.cell.get()
    h.cell.n.bump32()
    var s1 = h.cell + 1
    var s2 = h.cell - 1
    h.acc ^= 1
    var s3 = h.acc * 2
    h.cp->tick()
    var cc = h.cell
    cc.tick()
    h.cell = cc

    S::count.bump()
    return (n as i32) + (g as i32) + (s1 as i32) + (s2 as i32) + (s3 as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_pack_receiver.k:70:5: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: 'bump' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:70:9: note [{{.*}}]: copy 'v' into a local, call 'bump' on the local and store it back
// CHECK: layout_pack_receiver.k:71:13: error [SC497E]: 'v' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: 'next' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:76:5: error [SC497E]: 'arr' is aligned to 1 in the '@packed' record 'P', but '{{.*}}' needs 8: 'bump' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:80:5: error [SC497E]: 'v' is aligned to 4 in the '@pack(4)' record 'Q', but '{{.*}}' needs 8: 'bump' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:84:5: error [SC497E]: 'cell' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'tick' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:85:13: error [SC497E]: 'cell' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'get' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:86:5: error [SC497E]: 'cell' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'bump32' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:87:14: error [SC497E]: 'cell' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'op +' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:89:5: error [SC497E]: 'acc' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'op ^=' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver.k:90:14: error [SC497E]: 'acc' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'op *' takes it by reference as 'self', which would claim an alignment it does not have
