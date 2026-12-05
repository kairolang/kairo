// A method named through its type is no value in any position: an argument
// (positional, named, to a method, to a generic parameter), an arm of a
// value-producing `if` or `match`, and a closure's expression body each get
// SC094E at the name; so does an overload set as an arm. A static method and
// a generic function the parameter's `fn` type deduces stay values. An
// overload set as an argument is left to the candidates' parameters.

class Sq {
    var w: f64
    fn area(const self) -> f64 { return self.w * self.w }
    fn grow(self) -> void { self.w += 1.0 }
    fn app(self, f: fn (*Sq) -> f64) -> f64 { return f(&self) }
    static fn unit() -> f64 { return 1.0 }
}

fn two() -> i32 { return 2 }
fn two(a: i32) -> i32 { return a }
fn <T> pick(a: T, b: T) -> T { return a }
fn apply(f: fn (*Sq) -> f64, p: *Sq) -> f64 { return f(p) }
fn <F> gen(f: F) -> i32 { return 0 }
fn take_unit(f: fn () -> f64) -> f64 { return f() }
fn take_f64(f: fn () -> f64) -> f64 { return f() }
fn take_pick(f: fn (i32, i32) -> i32) -> i32 { return f(1, 2) }

fn args(s: Sq) -> f64 {
    var a = apply(Sq::area, &s)
    var b = apply(f: Sq::area, p: &s)
    var c = s.app(Sq::area)
    var d = gen(Sq::grow)
    var e = s.app(Sq::grow)
    return a + b + c
}

fn arms(s: Sq, k: i32) -> i32 {
    var f = if k > 0 => Sq::area else => Sq::area
    var g = match k {
        case 1 => Sq::area
        default => Sq::area
    }
    return 0
}

fn closure_body() {
    var h = fn () = Sq::area
    var o = if true => two else => two
}

// Values: nothing to report.
fn controls() -> f64 {
    var u = take_unit(Sq::unit)
    var p = take_pick(pick)
    var q = if true => Sq::unit else => Sq::unit
    return u + (p as f64) + q()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG-DAG: {{.*}}method_value_positions.k:26:19: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:27:22: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:28:19: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:29:17: error [SC094E]: 'Sq::grow' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:30:19: error [SC094E]: 'Sq::grow' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:45:24: error [SC094E]: 'two' names an overloaded function, not a value; call it
// DIAG-DAG: {{.*}}method_value_positions.k:45:36: error [SC094E]: 'two' names an overloaded function, not a value; call it
// DIAG-DAG: {{.*}}method_value_positions.k:35:25: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:35:42: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:37:19: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:38:20: error [SC094E]: 'Sq::area' is a function, not a value here; call it
// DIAG-DAG: {{.*}}method_value_positions.k:44:21: error [SC094E]: 'Sq::area' is a function, not a value here; call it
