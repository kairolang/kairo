// A generic value parameter of any scalar type: `bool`, `char`, `byte` and
// the floats f16 to f128. The argument is a literal, an `eval` constant, or
// an expression of those with the arithmetic, comparison and bool operators,
// and two arguments with the same value are the same type.
eval ON       = true
eval LIMIT    = 4
eval HALF     = 0.5
eval RATE: f32 = 0.1

class <eval B: bool> Flag {
    fn Flag(self) { }
    fn get(const self) -> i32 { return if B => 1 else => 0 }
}

class <eval F: f32> Gain {
    fn Gain(self) { }
    fn at(const self, x: f32) -> f32 { return x * F }
}

class <eval D: f64> Step {
    fn Step(self) { }
    fn get(const self) -> f64 { return D }
}

fn <eval D: f64> twice(s: Step<D>) -> Step<D * 2.0> { return Step<D * 2.0>() }
fn <eval N: bool> divide(a: usize) -> usize { return a / (if N => 2 else => 1) }
fn <eval C: char> code() -> i32 { return C as i32 }
fn <eval X: byte> raw() -> i32 { return X as i32 }
fn <eval H: f16> half() -> f64 { return H }
fn <eval Q: f128> quad() -> f64 { return Q as f64 }
fn <eval N: usize> big() -> i32 { return Flag<N > 8>().get() }

fn main() -> i32 {
    // one type each, however the value is written
    var f: Flag<true> = Flag<ON>()
    f = Flag<!false>()
    f = Flag<LIMIT == 4 && ON>()
    f = Flag<1.5 < 2.0>()
    var g: Gain<3.0> = Gain<1.5 * 2.0>()
    g = Gain<3>()
    g = Gain<3.00f32>()
    var s: Step<1.0> = twice(Step<HALF>())
    s = Step<HALF + HALF>()

    var r = f.get() + Flag<false>().get()                       // 1
    r += divide<true>(8) as i32 + divide<false>(8) as i32       // 4 + 8
    r += code<'a'>() - 90 + code<'é'>() - 230                   // 7 + 3
    r += raw<3>() + raw<200 as byte>() - 198                    // 5
    r += g.at(2.0) as i32                                       // 6
    r += if Gain<RATE>().at(1.0) == 0.1f32 => 1 else => 0       // rounded once, to f32
    r += s.get() as i32                                         // 1
    r += half<1.5>() as i32 + quad<2.25>() as i32               // 1 + 2
    r += big<9>() + big<8>()                                    // 1
    r += if Step<f64::MAX>().get() == f64::MAX => 1 else => 0   // 1
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 41
