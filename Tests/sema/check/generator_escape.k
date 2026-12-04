// A generator keeps references to `self` and to its `@inout` arguments
// (functions-generators.mdx, Generator lifetimes). Kept past the life of
// what it borrows, it is an error at the escape with a note at the borrow:
// over a temporary, initializing a variable, assigned or returned; over a
// local or a by-value parameter, returned, stored through a parameter, or
// stored to a variable declared outside the local's block. A generator
// handed by value to another generator's call is in that one's frame.

class L {
    pub var n: i32 = 3
    fn gen(const self) -> yield i32 {
        for i in 0..self.n { yield i }
    }
}

struct Box {
    pub var inner: L = L()
}

class Keep {
    pub var g: Yield<i32>? = null
}

fn make() -> L { return L() }
fn make_box() -> Box { return Box() }
fn by_inout(@inout l: L) -> yield i32 { yield l.n }

fn twice(g: Yield<i32>) -> yield i32 {
    for x in g { yield x * 2 }
}

fn ret_temp() -> Yield<i32> {
    return make().gen()
}

fn ret_temp_expr() -> Yield<i32> = L().gen()

fn ret_local() -> Yield<i32> {
    var l = L()
    return l.gen()
}

fn ret_held() -> Yield<i32> {
    var l = L()
    var g = l.gen()
    return g
}

fn ret_param(l: L) -> Yield<i32> {
    return l.gen()
}

fn ret_inout() -> Yield<i32> {
    var l = L()
    return by_inout(&l)
}

fn ret_nested() -> Yield<i32> {
    return twice(make().gen())
}

fn into_outer() -> i32 {
    var g = make_box().inner.gen()
    {
        var l = L()
        g = l.gen()
    }
    var s = 0
    for x in g { s += x }
    return s
}

fn into_param(k: *Keep) {
    var l = L()
    k->g = l.gen()
}

fn into_inout(@inout g: Yield<i32>) {
    var l = L()
    g = l.gen()
}

fn main() -> i32 {
    var it = make().gen()
    it = L().gen()
    var s = 0
    for x in it { s += x }
    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generator_escape.k:33:12: error [SC001E]: a generator that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape.k:33:12: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape.k:36:36: error [SC001E]: a generator that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape.k:36:36: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape.k:40:12: error [SC001E]: a generator that borrows 'l' is returned from the function, but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape.k:40:12: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:46:12: error [SC001E]: a generator that borrows 'l' is returned from the function, but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape.k:45:13: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:50:12: error [SC001E]: a generator that borrows 'l' is returned from the function, but 'l' is destroyed when the function returns
// CHECK-NEXT: generator_escape.k:50:12: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:55:12: error [SC001E]: a generator that borrows 'l' is returned from the function, but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape.k:55:22: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:59:12: error [SC001E]: a generator that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape.k:59:18: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape.k:63:13: error [SC001E]: a generator that borrows a temporary initializes 'g', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape.k:63:13: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape.k:66:13: error [SC001E]: a generator that borrows 'l' is stored to 'g', which is declared outside the block of 'l', but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape.k:66:13: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:75:12: error [SC001E]: a generator that borrows 'l' is stored through the parameter 'k', which outlives 'l', but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape.k:75:12: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:80:9: error [SC001E]: a generator that borrows 'l' is stored to the parameter 'g', which outlives 'l', but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape.k:80:9: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape.k:84:14: error [SC001E]: a generator that borrows a temporary initializes 'it', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape.k:84:14: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape.k:85:10: error [SC001E]: a generator that borrows a temporary is assigned, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape.k:85:10: note [I900N]: the generator borrows this temporary
