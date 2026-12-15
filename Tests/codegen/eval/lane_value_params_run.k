// A lane vector or mask as a generic value parameter. The argument is a list
// with one element per lane or an `eval` constant, and two arguments with the
// same lanes are the same type.
type F4 = __builtin_f32x4
type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

eval RAMP: F4 = [1.0, 2.0, 3.0, 4.0]
eval ODD: M4  = [true, false, true, false]

class <eval K: F4> Filter {
    fn Filter(self) { }
    fn apply(const self, x: F4) -> F4 { return x * K }
    fn lane(const self) -> f32 { return K[1] }
}

class <eval S: I4, eval M: M4> Pick {
    fn Pick(self) { }
    fn sum(const self) -> i32 {
        var r = 0
        for var i: usize = 0; i < 4; ++i {
            r += if M[i] => S[i] else => 0
        }
        return r
    }
}

class <T, eval V: T> Const {
    fn Const(self) { }
    fn get(const self) -> T { return V }
}

fn <eval K: F4> scale(x: F4) -> f32 { return (x * K)[3] }

fn main() -> i32 {
    var f: Filter<[1.0, 2.0, 3.0, 4.0]> = Filter<RAMP>()    // one type
    f = Filter<[1, 2.00, 1.5 * 2.0, 4]>()
    var two: F4 = [2.0, 2.0, 2.0, 2.0]
    var r = f.apply(two)[2] as i32 + f.lane() as i32        // 6 + 2
    r += Pick<[1, 2, 3, 4], ODD>().sum()                    // 4
    r += Pick<[1, 2, 3, 4], [false, true, false, true]>().sum() // 6
    r += scale<RAMP>(two) as i32                            // 8
    r += Const<F4, [0.5, 1.0, 1.5, 7.0]>().get()[3] as i32  // 7
    return r                                                // 33
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 33
