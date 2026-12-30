// A local declared with no initializer whose default keeps a view of a temporary
// is fine as long as every path assigns a whole value to it before anything
// reads it: a path that returns first, one that never comes to a read, and a
// loop that is left only after the assignment included. A read of the variable
// or of a part of it, a capture and an address count as reads, and so does an
// 'op finally' that may read the view when the first value ends. An assignment
// to a part gives no whole value. An array keeps the error where it is declared.

fn mk() -> string {
    var n = 1
    return f" text {n} "
}

class Kept {
    pub var s: string

    fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }
}

class H {
    pub var k: Kept
    pub var n: i32
}

fn make(s: string) -> H {
    return H { k: Kept(s), n: 1 }
}

fn size_of(const h: H) -> usize {
    return h.k.s.size()
}

fn fill(@inout h: H) {
    h = make("filled")
}

fn may_fail(n: i32) panic(i32) -> H {
    if n > 3 {
        panic n
    }

    return make("made")
}

fn never_read() {
    var x: H
}

fn assigned_first() -> usize {
    var x: H
    x = make("a")
    return x.k.s.size()
}

fn both_branches(b: bool) -> usize {
    var x: H
    if b {
        x = make("a")
    } else {
        x = make("b")
    }

    return x.k.s.size()
}

fn returns_first(b: bool) -> usize {
    var x: H
    if b {
        return 0
    }

    x = make("a")
    return x.k.s.size()
}

fn loop_left_after() -> usize {
    var x: H
    while true {
        x = make("a")
        break
    }

    return x.k.s.size()
}

fn each_round() -> usize {
    var n: usize = 0
    for var i = 0; i < 3; ++i {
        var x: H
        x = make("a")
        n += x.k.s.size()
    }

    return n
}

fn only_its_type() -> usize {
    var x: H
    var y: typeof x = make("y")
    x = make("a")
    return x.k.s.size() + y.k.s.size()
}

fn in_pair(p: (H, i32)) -> usize {
    var x: H
    var n: i32
    (x, n) = p
    return x.k.s.size()
}

fn read_first() -> usize {
    var x: H
    var n    = x.k.s.size()
    x = make("a")
    return n
}

fn read_whole() -> usize {
    var x: H
    return size_of(x)
}

fn one_branch(b: bool) -> usize {
    var x: H
    if b {
        x = make("a")
    }

    return x.k.s.size()
}

fn own_value() -> usize {
    var x: H
    x = H { k: Kept(x.k.s), n: 1 }
    return x.k.s.size()
}

fn loop_may_not_run(n: i32) -> usize {
    var x: H
    for var i = 0; i < n; ++i {
        x = make("a")
    }

    return x.k.s.size()
}

fn read_in_round() -> usize {
    var x: H
    var n: usize = 0
    for var i = 0; i < 3; ++i {
        n += x.k.s.size()
        x = make("a")
    }

    return n
}

fn finally_reads(b: bool) -> i32 {
    var x: H
    var n: usize = 0
    finally {
        n = x.k.s.size()
    }

    if b {
        return 1
    }

    x = make("a")
    return 2
}

fn caught() -> usize {
    var x: H
    try {
        x = may_fail(1)
    } catch e: i32 { }

    return x.k.s.size()
}

fn captured() -> usize {
    var x: H
    var f    = fn ()|*x| -> usize { return x->k.s.size() }
    x = make("a")
    return f()
}

fn addressed() -> usize {
    var x: H
    fill(&x)
    return x.k.s.size()
}

fn part_only() -> usize {
    var x: H
    x.n = 2
    return x.k.s.size()
}

// The first value ends at the assignment, and its 'op finally' runs then.

static ones: [i32; 2] = [1, 1]

fn make_vec() -> [i32] {
    return [1, 2, 3]
}

class Part {
    pub var v: [i32;]

    fn Part(self, v: [i32;] = make_vec()) {
        self.v = v
    }
}

class Reads {
    pub var k: Part
    pub var n: usize

    pub fn op finally(self) {
        self.n = self.k.v.size()
    }
}

class Counts {
    pub var k: Part
    pub var n: usize

    pub fn op finally(self) {
        self.n = 0
    }
}

class Inner {
    pub var s: string
    pub var n: usize

    fn Inner(self, s: string = mk().trim()) {
        self.s = s
        self.n = 0
    }

    pub fn op finally(self) {
        self.n = self.s.size()
    }
}

class Outer {
    pub var i: Inner
}

fn end_reads() -> usize {
    var x: Reads
    x = Reads { k: Part(ones), n: 1 }
    return x.k.v.size()
}

fn part_end_reads() -> usize {
    var x: Outer
    x = Outer { i: Inner("a") }
    return x.i.s.size()
}

fn end_reads_other() -> usize {
    var x: Counts
    x = Counts { k: Part(ones), n: 1 }
    return x.k.v.size()
}

fn array() -> usize {
    var x: [H; 2]
    x[0] = make("a")
    return x[0].k.s.size()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: stored_default_view_assigned.k:114:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:115:16: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:121:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:122:20: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:126:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:131:12: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:135:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:136:21: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:141:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:146:12: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:150:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:153:14: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:161:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:164:13: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:176:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:181:12: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:185:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:186:22: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:192:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:193:11: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:198:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:200:12: note [{{.*}}]: 'x' is read here, on a path that has not assigned a whole value to it
// CHECK-DAG: stored_default_view_assigned.k:256:9: error [SC484E]: a slice that borrows a temporary is stored by 'Part' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:262:9: error [SC484E]: a string view that borrows a temporary is stored by 'Inner' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view_assigned.k:274:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
