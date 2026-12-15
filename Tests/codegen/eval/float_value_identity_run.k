// A float value argument names its type by its bits (generics.mdx, Value
// parameters): -0.0 and 0.0 are two types, every NaN an argument computes is
// one, and a generic body's computed value names the type the plain argument
// does. A zero divisor gives an infinity there, as at run time.

class <eval F: f64> Gain {
    fn Gain(self) { }
    fn inv(const self) -> f64 { return 1.0 / F }
    fn v(const self) -> f64 { return F }
}

class <eval F: f32> Gain32 {
    fn Gain32(self) { }
    fn v(const self) -> f32 { return F }
}

class <eval F: f128> Wide {
    fn Wide(self) { }
    fn v(const self) -> f128 { return F }
}

struct P {
    var x: f64
    var y: f64
}

class <eval A: P> Pair {
    fn Pair(self) { }
    fn inv(const self) -> f64 { return 1.0 / A.x }
}

eval NEG:   f64 = -0.0
eval NOT_A: f64 = 0.0 / 0.0

fn zero(a: Gain<0.0>) -> i32 { return 1 }
fn zero(a: Gain<-0.0>) -> i32 { return 2 }
fn same(a: Gain<0.0 / 0.0>) -> i32 { return 1 }

fn <eval F: f64> minus() -> Gain<-F> { return Gain<-F>() }
fn <eval F: f64> quot() -> Gain<F / F> { return Gain<F / F>() }
fn <eval F: f64> over() -> Gain<1.0 / F> { return Gain<1.0 / F>() }
fn <eval F: f32> less() -> f32 { return Gain32<F / 2.0 - F>().v() }
fn <eval F: f128> wide() -> f128 { return Wide<F / F>().v() }

fn main() -> i32 {
    var r = zero(Gain<0.0>()) + zero(Gain<NEG>())                  // 3
    r += zero(minus<0.0>()) + zero(minus<-0.0>())                  // 3
    r += same(Gain<NOT_A>()) + same(quot<0.0>())                   // 2
    r += same(minus<NOT_A>())                                      // 1
    r += if Gain<-0.0>().inv() < -1.0e300 => 1 else => 0           // 1
    r += if over<0.0>().v() > 1.0e300 => 1 else => 0               // 1
    r += if over<-0.0>().v() < -1.0e300 => 1 else => 0             // 1
    r += if over<4.0>().v() == 0.25 => 1 else => 0                 // 1
    r += if less<3.0>() == -1.5 => 1 else => 0                     // 1
    r += if wide<0.0>().is_nan() && wide<2.0>() == 1.0 => 1 else => 0 // 1
    r += if Pair<P { x: -0.0, y: 1.0 }>().inv() < -1.0e300 => 1 else => 0 // 1
    return r                                                       // 16
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -w %s -o %t.exe
// RUN: %t.exe; test $? -eq 16
