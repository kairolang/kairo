// A by-value parameter is the function's own copy, so an address of another
// parameter or of a local of the body, stored into a part of it, ends with
// the body as that local does. A part behind a pointer, a slice or a
// reference is the caller's, and so is an '@inout' or '@move' parameter.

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

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: by_value_param_part_borrow.k:98:19: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'w', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: by_value_param_part_borrow.k:109:15: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:114:11: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:119:14: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:124:14: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'w', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:129:12: error [SC484E]: a 'Word' that borrows 'p' is returned from the function, but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:188:22: error [SC484E]: a pointer that borrows 'p' is stored through the parameter 'self', which outlives 'p', but 'p' is destroyed when the function returns
// CHECK: by_value_param_part_borrow.k:211:27: error [SC484E]: a slice that borrows 'v' is stored by 'keep_view' past the call, but 'v' is destroyed at the end of its block
