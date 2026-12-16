// In a generic body a `T?` takes what its `T` takes, or null: another
// parameter's value or a concrete one is refused wherever it is written, as it
// is for a `T`, and no instance decides it.

struct <T> Box {
    var v: T?
}

class <T> Cell {
    pub var v: T?
    fn Cell(self, v: T?) {
        self.v = null
    }

    fn put(self, v: T) { }
}

class <T> Plain {
    fn Plain(self, v: T) { }
}

fn <T, U> built(a: U) {
    var c = Cell<T>(a)
    var p = Plain<T>(a)
    var b = Box<T> { v: a }
}

fn <T> concrete(a: i64) {
    var c     = Cell<T>(a)
    var d     = Cell<T>(5)
    var e: T? = a
}

fn <T, U> stored(a: U, n: U?) {
    var v: [T?]
    var m: {i32: T?}
    var b            = Box<T> { v: null }
    var o: T?        = null
    v[0] = a
    m[1] = a
    b.v  = a
    o    = a
    o    = n
}

fn <T, U> returned(a: U) -> T? {
    return a
}

fn <T, U> method(c: *Cell<T>, a: U) {
    var q: [T]
    c->put(a)
    q.push(a)
}

// the instance decides in a branch that tests the parameter
fn <T, U> tested(a: U) -> T? {
    eval if typeof T == typeof U {
        return a
    } else {
        return null
    }
}

fn <T, U> tested_bare(a: U, b: T) -> T {
    eval if typeof U == typeof T {
        return a
    } else {
        return b
    }
}

fn <T, U> same(a: U) -> T? requires __builtin_is_same<T, U>() {
    return a
}

fn <T, U> same_null(a: U?) -> T? requires __builtin_is_same<T, U>() {
    return a
}

enum <T> Slot {
    Full { v: T },
    Empty,
}

fn <T, U> filled(a: U) {
    var s = Slot<T>::Full { v: a }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error"
// CHECK: :23:21: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :24:22: error [SC028E]: cannot convert 'U' to 'T'{{$}}
// CHECK: :25:25: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :29:25: error [SC028E]: cannot convert 'i64' to 'T?'; no bound of 'T' converts a value to it
// CHECK: :28:5: note [R051N]: 'T' is declared with no bound
// CHECK: :30:25: error [SC028E]: cannot convert 'i32' to 'T?'
// CHECK: :31:17: error [SC028E]: cannot convert 'i64' to 'T?'
// CHECK: :39:12: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :40:12: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :41:12: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :42:12: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :43:12: error [SC028E]: cannot convert 'U?' to 'T?'
// CHECK: :47:12: error [SC028E]: cannot convert 'U' to 'T?'
// CHECK: :52:12: error [SC028E]: cannot convert 'U' to 'T'{{$}}
// CHECK: :53:12: error [SC028E]: cannot convert 'U' to 'T'{{$}}
// CHECK: :87:32: error [SC028E]: cannot convert 'U' to 'T'{{$}}
