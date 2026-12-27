// `= default` on an array or a tuple asks for a default of each element, so a
// type parameter that no bound gives a constructor taking no arguments is an
// error there as on a value of the parameter itself, nested and through an
// associated type too. A type that has a default whatever its argument is and
// a parameter whose bound declares the constructor are not, nor is the
// declaration without the word

interface Make {
    fn Make(self)
}

interface Bare {
    type Node
    fn first(const self) -> i32
}

interface Built {
    type Node impl Make
    fn first(const self) -> i32
}

fn <T> bad(y: T) {
    var   a: [T; 2]          = default
    var   b: (T, i32)        = default
    var   c: (i32, T)        = default
    var   d: [[T; 2]; 3]     = default
    var   e: [(T, i32); 2]   = default
    var   f: (i32, (i32, T)) = default
    var   g: ([T], [T; 2])   = default
    const h: [T; 2]          = default
}

fn <T impl Bare> bad_assoc(y: T) {
    var a: [T::Node; 2]   = default
    var b: (i32, T::Node) = default
}

class <T> BadFields {
    var    a: [T; 2]   = default
    var    b: (T, i32) = default
    static c: [T; 2]   = default
    fn BadFields(self) { }
}

fn <T> ok(y: T) {
    var a: [T]                = default
    var b: {string: T}        = default
    var c: T?                 = default
    var d: *T?                = default
    var e: ([T], T?)          = default
    var f: [T?; 2]            = default
    var g: [*T?; 2]           = default
    var h: ({string: T}, i32) = default
    var i: [[T]; 2]           = default
}

fn <T impl Make> ok_bound(y: T) {
    var a: T        = default
    var b: [T; 2]   = default
    var c: (T, i32) = default
}

fn <T impl Built> ok_assoc(y: T) {
    var a: [T::Node; 2]   = default
    var b: (i32, T::Node) = default
}

struct <T> OkFields {
    var a: [T]        = default
    var b: [T?; 2]    = default
    var c: ([T], i32) = default
}

fn <T> plain(y: T) {
    var a: [T; 2]
    var b: (T, i32)
}

class Unit impl Make {
    var n: i32 = 1
    fn Unit(self) { }
}

fn main() -> i32 {
    ok(true)
    ok(3)
    ok_bound(Unit())
    plain(true)
    plain(3)
    var f: OkFields<bool> = default
    return f.a.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it"
// CHECK: default_init_word_params.k:23:32: error [SC519E]: 'a' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_params.k:24:32: error [SC519E]: 'b' cannot start from a default: element 0 of '(T, i32)' has no default (no bound of 'T' declares a constructor taking no arguments, so it has no default)
// CHECK: default_init_word_params.k:25:32: error [SC519E]: 'c' cannot start from a default: element 1 of '(i32, T)' has no default (no bound of 'T' declares a constructor taking no arguments, so it has no default)
// CHECK: default_init_word_params.k:26:32: error [SC519E]: 'd' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_params.k:27:32: error [SC519E]: 'e' cannot start from a default: element 0 of '(T, i32)' has no default (no bound of 'T' declares a constructor taking no arguments, so it has no default)
// CHECK: default_init_word_params.k:28:32: error [SC519E]: 'f' cannot start from a default: element 1 of '(i32, (i32, T))' has no default (element 1 of '(i32, T)' has no default (no bound of 'T' declares a constructor taking no arguments, so it has no default))
// CHECK: default_init_word_params.k:29:32: error [SC519E]: 'g' cannot start from a default: element 1 of '([T], [T; 2])' has no default (no bound of 'T' declares a constructor taking no arguments, so it has no default)
// CHECK: default_init_word_params.k:30:32: error [SC519E]: 'h' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_params.k:34:29: error [SC519E]: 'a' cannot start from a default: no bound of 'T::Node' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_params.k:35:29: error [SC519E]: 'b' cannot start from a default: element 1 of '(i32, T::Node)' has no default (no bound of 'T::Node' declares a constructor taking no arguments, so it has no default)
// CHECK: default_init_word_params.k:39:26: error [SC519E]: 'a' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_params.k:40:26: error [SC519E]: 'b' cannot start from a default: element 0 of '(T, i32)' has no default (no bound of 'T' declares a constructor taking no arguments, so it has no default)
// CHECK: default_init_word_params.k:41:26: error [SC519E]: 'c' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
