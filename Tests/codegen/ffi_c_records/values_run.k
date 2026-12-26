// Records and nullable pointers cross a C call by value in both directions, and
// through a function pointer, with their values intact. The program returns the
// number of the first check that fails.

@layout(c)
struct Point {
    var x: f32
    var y: f32
}

@layout(c)
struct Pair {
    var a: i32
    var b: i32

    fn Pair(self, a: i32, b: i32) {
        self.a = a
        self.b = b
    }
}

@layout(c)
struct Triple {
    var a: i64 = 0
    var b: i64 = 0
    var c: i64 = 0

    fn Triple(self) { }
}

ffi "c" fn c_sum(p: Point) -> f32
ffi "c" fn c_swap(p: Point) -> Point
ffi "c" fn c_pair(a: i32) -> Pair
ffi "c" fn c_triple(a: i64) -> Triple
ffi "c" fn c_cell(yes: i32) -> unsafe *i32?
ffi "c" fn c_add(v: Pair, n: i32) -> Pair
ffi "c" fn c_give() -> unsafe fn(Pair, i32) -> Pair
ffi "c" fn c_is_add(f: unsafe fn(Pair, i32) -> Pair) -> i32
ffi "c" fn c_call(f: unsafe fn(Pair, i32) -> Pair) -> i32
ffi "c" fn c_calls_kairo() -> i32

ffi "c" fn k_pair(a: i32) -> Pair {
    return Pair(a, a + 1)
}

ffi "c" fn k_swap(p: Point) -> Point {
    return Point { x: p.y, y: p.x }
}

ffi "c" fn k_cell(p: unsafe *i32?) -> unsafe *i32? {
    return p
}

ffi "c" fn k_add(v: Pair, n: i32) -> Pair {
    return Pair(v.a + n, v.b + n)
}

fn add(v: Pair, n: i32) -> Pair {
    return Pair(v.a + n, v.b + n)
}

struct Table {
    var add: unsafe fn(Pair, i32) -> Pair
}

struct <T> Ops {
    var add: unsafe fn(T, i32) -> T
}

ffi "c" fn c_ops() -> unsafe *Ops<Pair>
ffi "c" fn c_use(o: unsafe *Ops<Pair>) -> i32

fn is(p: Pair, a: i32, b: i32) -> bool {
    return p.a == a && p.b == b
}

fn calls() -> i32 {
    var p = Point { x: 1.5, y: 2.5 }
    if c_sum(p) != 4.0 {
        return 1
    }

    var s = c_swap(p)
    if s.x != 2.5 || s.y != 1.5 {
        return 2
    }

    if !is(c_pair(5), 5, 6) {
        return 3
    }

    var t = c_triple(7)
    if t.a != 7 || t.b != 8 || t.c != 9 {
        return 4
    }

    if c_cell(1) == null || c_cell(0) != null {
        return 5
    }

    return if c_calls_kairo() == 1 => 0 else => 6
}

fn held(f: (unsafe fn(Pair, i32) -> Pair)?) -> (fn(Pair, i32) -> Pair)? {
    return f
}

fn pointers() -> i32 {
    if c_call(c_add) != 1 || c_call(k_add) != 1 || c_call(add) != 1 {
        return 7
    }

    if c_call(fn (v: Pair, n: i32) -> Pair { return Pair(v.a + n, v.b + n) }) != 1 {
        return 8
    }

    // C sees its own function, not one that calls it
    if c_is_add(c_add) != 1 || c_is_add(add) != 0 {
        return 9
    }

    var given = c_give()
    if !is(given(Pair(1, 2), 3), 4, 5) || given != c_add {
        return 10
    }

    // one function has one address
    var mine: unsafe fn(Pair, i32) -> Pair = add
    if mine != add || mine == given || !is(mine(Pair(1, 2), 3), 4, 5) {
        return 11
    }

    var value: fn(Pair, i32) -> Pair = given
    if !is(value(Pair(1, 2), 3), 4, 5) {
        return 12
    }

    var some? = held(given)
    if some == null || held(null) != null {
        return 13
    }

    var table = Table { add: add }
    table.add = c_add
    return if is(table.add(Pair(1, 2), 3), 4, 5) => 0 else => 14
}

// records no declaration at file scope can name
struct <T> Grid {
    struct Cell {
        var a: T
        var b: T

        fn Cell(self, a: T, b: T) {
            self.a = a
            self.b = b
        }
    }

    var size: T
}

class Plan {
    pub var size: i32 = 0

    struct Step {
        var a: i32
        var b: i32

        fn Step(self, a: i32, b: i32) {
            self.a = a
            self.b = b
        }
    }
}

ffi "c" fn c_cells() -> unsafe *Ops<Grid<i32>::Cell>
ffi "c" fn c_steps() -> unsafe *Ops<Plan::Step>

fn move_cell(v: Grid<i32>::Cell, n: i32) -> Grid<i32>::Cell {
    return Grid<i32>::Cell(v.a + n, v.b + n)
}

fn <T> cell(f: unsafe fn(Grid<T>::Cell, i32) -> Grid<T>::Cell, a: T, b: T) -> T {
    return f(Grid<T>::Cell(a, b), 3).b
}

fn swap(v: Pair) -> Pair {
    return Pair(v.b, v.a)
}

fn <...T> spread(f: unsafe fn(T...) -> Pair, ...v: T) -> Pair {
    return f(v...)
}

fn nested() -> i32 {
    var c = apply(c_cells(), Grid<i32>::Cell(1, 2))
    if c.a != 4 || c.b != 5 || cell(move_cell, 1, 2) != 5 {
        return 21
    }

    var s = apply(c_steps(), Plan::Step(1, 2))
    if s.a != 4 || s.b != 5 {
        return 22
    }

    return if is(spread(swap, Pair(1, 2)), 2, 1) => 0 else => 23
}

fn <T> twice(f: unsafe fn(T, i32) -> T, v: T) -> T {
    return f(f(v, 1), 1)
}

fn <T> apply(o: unsafe *Ops<T>, v: T) -> T {
    return unsafe (o->add)(v, 3)
}

fn <T> ops(f: unsafe fn(T, i32) -> T) -> Ops<T> {
    return Ops<T> { add: f }
}

fn more(v: i32, n: i32) -> i32 {
    return v + n
}

// the same pointers where only an instance knows the record
fn generic() -> i32 {
    if !is(twice(c_add, Pair(1, 2)), 3, 4) || !is(twice(add, Pair(1, 2)), 3, 4) {
        return 15
    }

    if !is(twice(c_give(), Pair(1, 2)), 3, 4) || twice(more, 5) != 7 {
        return 16
    }

    if !is(apply(c_ops(), Pair(1, 2)), 4, 5) {
        return 17
    }

    var o = ops(add)
    if unsafe (c_use(&o as unsafe *Ops<Pair>)) != 1 {
        return 18
    }

    var f: unsafe fn(Pair, i32) -> Pair = o.add
    return if f == add && is(f(Pair(1, 2), 3), 4, 5) => 0 else => 19
}

type Quiet = @unwind(never) unsafe fn(Pair, i32) -> Pair

// a pointer no exception leaves goes where a plain one is wanted, and is equal to it
fn quiet() -> i32 {
    var q: Quiet = add
    if !is(q(Pair(1, 2), 3), 4, 5) || c_call(q) != 1 {
        return 24
    }

    var f: unsafe fn(Pair, i32) -> Pair = q
    if f != add || !is(f(Pair(1, 2), 3), 4, 5) {
        return 25
    }

    q = c_add
    if c_is_add(q) != 1 || !is(q(Pair(1, 2), 3), 4, 5) {
        return 26
    }

    q = fn (v: Pair, n: i32) -> Pair { return Pair(v.a - n, v.b - n) }
    var value: fn(Pair, i32) -> Pair = q
    return if is(value(Pair(5, 6), 3), 2, 3) => 0 else => 27
}

type Add = unsafe fn(Pair, i32) -> Pair

ffi "c" fn c_maybe(f: Add?) -> i32
ffi "c" fn c_give_maybe(yes: i32) -> Add?
ffi "c" fn k_call(f: fn(Pair, i32) -> Pair) -> i32 {
    return f(Pair(1, 2), 3).b
}

// a callback C may leave out, and a `fn` parameter, which C passes a pointer for
fn optional() -> i32 {
    if c_maybe(null) != 0 || c_maybe(add) != 1 || c_maybe(c_add) != 1 {
        return 28
    }

    var g? = c_give_maybe(1)
    if g == null || c_give_maybe(0) != null || g != c_add || !is(g(Pair(1, 2), 3), 4, 5) {
        return 29
    }

    return if k_call(add) == 5 => 0 else => 30
}

fn fails(f: unsafe fn(Pair, i32) -> Pair) panic(unsafe fn(Pair, i32) -> Pair) -> i32 {
    panic f
}

// a pointer is an error value like any other
fn thrown() -> i32 {
    try {
        return fails(add)
    } catch f: unsafe fn(Pair, i32) -> Pair {
        return if f == add && is(f(Pair(1, 2), 3), 4, 5) => 0 else => 20
    }
}

fn main() -> i32 {
    var bad = calls()
    if bad == 0 {
        bad = pointers()
    }

    if bad == 0 {
        bad = generic()
    }

    if bad == 0 {
        bad = nested()
    }

    if bad == 0 {
        bad = quiet()
    }

    if bad == 0 {
        bad = optional()
    }

    return if bad != 0 => bad else => thrown()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c -std=c17 -c %S/inputs/values.c -o %t.d/c.o
// RUN: %kairo %s -A C890W %t.d/c.o -o %t.d/host.exe --cache-dir %t.d/c0 && %t.d/host.exe
// RUN: %if wine %{ %if sysroot-x86_64-windows-msvc %{ %bundled_clang --target=x86_64-windows-msvc -std=c17 -c %S/inputs/values.c -o %t.d/x64.obj %} %}
// RUN: %if wine %{ %if sysroot-x86_64-windows-msvc %{ %kairo %s --target=x86_64-windows-msvc -A C890W -A L002W %t.d/x64.obj -o %t.d/x64.exe --cache-dir %t.d/c1 && %wine %t.d/x64.exe %} %}
// RUN: %if wine %{ %if sysroot-i686-windows-msvc %{ %bundled_clang --target=i686-windows-msvc -std=c17 -c %S/inputs/values.c -o %t.d/x86.obj %} %}
// RUN: %if wine %{ %if sysroot-i686-windows-msvc %{ %kairo %s --target=i686-windows-msvc -O2 -A C890W -A L002W %t.d/x86.obj -o %t.d/x86.exe --cache-dir %t.d/c2 && %wine %t.d/x86.exe %} %}
