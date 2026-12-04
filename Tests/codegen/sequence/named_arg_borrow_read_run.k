// A named argument of a type that cannot be copied (a MOVE class, an
// imported class with no copy and no move, a generic parameter's type at a
// move-only instance), bound ahead of the call to keep the written order, is
// bound as a borrow: never a snapshot the type cannot make. The callee sees
// what an effect written before the argument did, and nothing is copied or
// moved.

ffi "c++" import "no_transfer_borrow.h"

var moves: i32 = 0

interface Counter {
    fn get(const self) -> i32
    fn bump(self) -> i32
}

class Mv impl Counter {
    pub var n: i32 = 0

    pub fn Mv(self, n: i32) {
        self.n = n
    }

    @move
    pub fn Mv(self, other: Self) {
        self.n  = other.n
        other.n = -1
        moves += 1
    }

    pub fn get(const self) -> i32 = self.n

    pub fn bump(self) -> i32 {
        self.n += 5
        return 3
    }
}

var gm: Mv = Mv(1)

fn setm() -> i32 { gm.n = 10; return 2 }
fn gp() -> *Mv { return &gm }
fn rd(const a: Mv, b: i32) -> i32 { return a.n * 100 + b }
fn dm(x: i32 = setm(), const a: Mv) -> i32 { return a.n * 100 + x }

// a global read after the effect written before it: 10
fn mv_global() -> i32 { gm.n = 1; return rd(b: setm(), a: gm) }
// the same read through a call's pointer: two effects, the read is a borrow
fn mv_deref() -> i32 { gm.n = 1; return rd(b: setm(), a: *gp()) }
// a local whose address escaped: the bump writes it first, 6
fn mv_escaped() -> i32 {
    var m = Mv(1)
    var *p = &m
    return rd(b: p->bump(), a: m)
}
// the default runs after the explicit argument; the borrow sees its write
fn mv_thunk() -> i32 { gm.n = 1; return dm(a: gm) }

fn pin_add(p: unsafe *Pinned<i32, 4>, v: i32) -> i32 {
    p->push_back(v)
    return v
}

fn pcount(const b: Pinned<i32, 4>, extra: i32) -> i32 {
    return (b.size() as i32) * 10 + extra
}

class Holder {
    var b: Pinned<i32, 4>
}

// a class with no copy and no move: 2 elements once the append has run
fn pinned(h: *Holder) -> i32 {
    return pcount(extra: pin_add(unsafe &h->b, 1), b: h->b)
}

fn <T impl Counter> gread(const s: T, at: i32) -> i32 = s.get() * 100 + at

// a generic parameter's type, read after the bump written before it
fn <T impl Counter> gnamed(p: *T) -> i32 {
    return gread(at: p->bump(), s: *p)
}

fn chk(c: bool) -> i32 { if c { return 1 } return 0 }

fn main() -> i32 {
    moves = 0
    var n = chk(mv_global() == 1002)
    n += chk(mv_deref() == 1002)
    n += chk(mv_escaped() == 603)
    n += chk(mv_thunk() == 1002)
    var h = Holder()
    h.b.push_back(5)
    n += chk(pinned(&h) == 21)
    var m = Mv(1)
    moves = 0
    n += chk(gnamed(&m) == 603)
    n += chk(moves == 0)
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// The read is bound beside the effect, as a borrow.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-NOT: error [
// IR: CODEGEN C++: {{.*}}named_arg_borrow_read_run.k
// IR-LABEL: mv_global() noexcept {
// IR: __kairo_carg{{[0-9]+}} = {{.*}}setm();
// IR-NEXT: auto && __kairo_carg{{[0-9]+}} ={{.*}}::gm);
// IR-LABEL: mv_deref() noexcept {
// IR: __kairo_carg{{[0-9]+}} = {{.*}}setm();
// IR-NEXT: auto && __kairo_carg{{[0-9]+}} ={{.*}}gp(){{.*}};

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
