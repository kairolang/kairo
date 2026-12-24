// A by-value parameter is the function's own copy, so an address of another
// parameter or of a local of the body, stored into a part of it, ends with
// the body as that local does. A part behind a pointer, a slice or a
// reference is the caller's, and so is an '@inout' or '@move' parameter.
// A parameter is destroyed after the locals of the body: when that runs an
// 'op finally', which can read the part, the store is refused as well.

class P {
    pub var v: i32

    pub fn P(self, v: i32) {
        self.v = v
    }

    @copy fn P(self, other: Self) = default

    pub fn op finally(self) { }
}

struct Hold {
    var p: *const i32
    var n: usize
}

union Word {
    var p: *const i32
    var n: usize
}

class Cell {
    pub var p: *const i32
    pub var n: usize

    pub fn Cell(self, p: *const i32) {
        self.p = p
        self.n = 0
    }
}

struct <T> Of {
    var p: *const T
    var n: usize
}

struct Views {
    var s: [*const i32;]
    var n: usize
}

struct Indirect {
    var h: *Hold
    var n: usize
}

fn ok_struct(p: P, w: Hold) -> usize {
    w.p = const &p.v
    return w.n
}

fn ok_union(p: P, w: Word) -> usize {
    unsafe {
        w.p = const &p.v
        return w.n
    }
}

fn ok_union_unused(p: P, w: Word) {
    unsafe {
        w.p = const &p.v
    }
}

fn ok_tuple(p: P, w: (*const i32, usize)) -> usize {
    w.0 = const &p.v
    return w.1
}

fn ok_class(p: P, w: Cell) -> usize {
    w.p = const &p.v
    return w.n
}

fn ok_generic(p: P, w: Of<i32>) -> usize {
    w.p = const &p.v
    return w.n
}

fn ok_body_local(w: Word) -> usize {
    var x: i32 = 1
    unsafe {
        w.p = const &x
        return w.n
    }
}

fn nested_block(w: Word) -> usize {
    {
        var x: i32 = 1
        unsafe {
            w.p = const &x
        }
    }

    unsafe {
        return w.n
    }
}

fn by_ref(p: P, @inout w: Word) {
    unsafe {
        w.p = const &p.v
    }
}

fn by_move(p: P, @move w: Hold) -> usize {
    w.p = const &p.v
    return w.n
}

fn behind_slice(p: P, w: Views) -> usize {
    w.s[0] = const &p.v
    return w.n
}

fn behind_pointer(p: P, w: Indirect) -> usize {
    w.h->p = const &p.v
    return w.n
}

fn returned(p: P) -> Word {
    return Word { p: const &p.v }
}

struct Outer {
    var w: Word
    var n: usize
}

fn ok_nested_union(p: P, o: Outer) -> usize {
    unsafe {
        o.w.p = const &p.v
    }

    return o.n
}

fn ok_narrowed(p: P, w: Hold?) -> usize {
    if w != null {
        w.p = const &p.v
        return w.n
    }

    return 0
}

fn <T> ok_generic_body(const q: T, w: Of<T>) -> usize {
    var x = q
    w.p = const &x
    return w.n
}

fn ok_closure() -> usize {
    var f = fn (w: Hold) -> usize {
        var x: i32 = 1
        w.p = const &x
        return w.n
    }

    return f(Hold { p: const &g, n: 0 })
}

static g: i32 = 0

fn ok_locals(p: P) -> usize {
    var w = Word { n: 0 }
    var o = Outer { w: Word { n: 0 }, n: 1 }
    unsafe {
        w.p   = const &p.v
        o.w.p = const &p.v
        return w.n + o.n
    }
}

union Self_ {
    var p: *const i32
    var n: usize

    fn op +=(self, p: P) {
        unsafe {
            self.p = const &p.v
        }
    }
}

struct Table {
    var rows: [[const i32;];]
    var one:  [const i32;]
    var n:    usize
}

fn keep_view(@inout slot: [const i32;], q: [const i32;]) {
    slot = q
}

fn ok_call_own_part(w: Table) -> usize {
    var v: [i32] = [1, 2]
    keep_view(&w.one, v[0..2])
    return w.n
}

fn call_behind_slice(w: Table) -> usize {
    var v: [i32] = [1, 2]
    keep_view(&w.rows[0], v[0..2])
    return w.n
}

static ones: [i32; 2] = [0, 0]

// Destroying one of these runs an 'op finally' that can read the address.

class Watch {
    pub var p:   *const i32
    pub var one: [const i32;]
    pub var n:   usize

    pub fn Watch(self) {
        self.p   = const &g
        self.one = ones
        self.n   = 0
    }

    @copy fn Watch(self, const other: Self) = default

    pub fn op finally(self) {
        self.n = *self.p as usize
    }
}

struct Nested {
    var w: Watch
    var n: usize
}

struct Listed {
    var ws: [Watch]
    var p:  *const i32
    var n:  usize
}

struct <T> With {
    var t: T
    var p: *const i32
    var n: usize
}

fn finally_reads_local(w: Watch) {
    var x: i32 = 1
    w.p = const &x
}

fn finally_reads_param(p: P, w: Watch) {
    w.p = const &p.v
}

fn finally_of_field(o: Nested) {
    var x: i32 = 1
    o.w.p = const &x
}

fn finally_of_element(l: Listed) {
    var x: i32 = 1
    l.p = const &x
}

fn finally_of_nullable(w: Watch?) {
    var x: i32 = 1
    if w != null {
        w.p = const &x
    }
}

fn <T> finally_of_instance(w: With<T>) {
    var x: i32 = 1
    w.p = const &x
}

fn call_with_finally(w: Watch) -> usize {
    var v: [i32] = [1, 2]
    keep_view(&w.one, v[0..2])
    return w.n
}

fn call_then_returned(w: Watch) -> Watch {
    var v: [i32] = [1, 2]
    keep_view(&w.one, v[0..2])
    return w
}

// These free their memory and run no 'op finally'.

struct Named {
    var name: string
    var ints: [i32]
    var p:    *const i32
    var w:    *Watch?
    var n:    usize
}

struct Rows {
    var rows: [[const i32;]]
    var by:   {i32: [const i32;]}
}

fn ok_owning_parts(s: Named) -> usize {
    var x: i32 = 1
    s.p = const &x
    return s.n
}

fn ok_pushed(out: [[const i32;]], r: Rows) {
    var v: [i32] = [1, 2]
    out.push(v[0..2])
    r.rows.push(v[0..2])
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: by_value_param_part_borrow.k:100:19: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'w', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:111:15: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:116:11: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:121:14: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:126:14: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:131:12: error [SC484E]: a 'Word' that borrows 'p' is returned from the function, but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:190:22: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'self', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:213:27: error [SC484E]: a slice that borrows 'v' is stored by 'keep_view' past the call, but 'v' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:258:11: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'w', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:262:11: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:267:13: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'o', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:272:11: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'l', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:278:15: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'w', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:284:11: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'w', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:289:23: error [SC484E]: a slice that borrows 'v' is stored by 'keep_view' past the call, but 'v' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:296:12: error [SC484E]: a 'Watch' that borrows 'v' is returned from the function, but 'v' is destroyed at the end of its block
