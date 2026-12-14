// `sizeof T` as a divisor in a generic is judged at each instance: where T
// is zero-sized it is 0, and the division does not compile (SC470E, at the
// divisor, naming the instance). A branch on `sizeof T == 0` (an `if` that
// returns, a value `if`, an `eval if`) leaves it out for that instance, and
// an instance whose T has a size reports nothing.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC470E

struct Marker { }
struct Empty { var m: Marker }

fn <T> per() -> usize {
    // CHECK: zero_divisor_instance.k:[[@LINE+3]]:{{[0-9]+}}: error [SC470E]: integer division by zero in 'per<Marker>': 'sizeof T' is 0 there, as 'T' is 'Marker', which is zero-sized
    // CHECK: zero_divisor_instance.k:{{[0-9]+}}:{{[0-9]+}}: note {{.*}}'per<Marker>' is instantiated here
    // CHECK: note {{.*}}a 'sizeof T == 0' branch before the division leaves it out for zero-sized types
    return 64 / sizeof T
}

fn <T> guarded() -> usize {
    if sizeof T == 0 {
        return 0
    }

    return 64 / sizeof T
}

fn <T> value_if() -> usize {
    return if (sizeof T == 0) => (0) else => 64 % sizeof T
}

fn <T> eval_guarded() -> usize {
    eval if sizeof T != 0 {
        return 64 / sizeof T
    }

    return 0
}

class <T> Pool {
    pub var n: usize = 0
    pub fn per_line(self) -> usize {
        var m: usize = 64
        // CHECK: zero_divisor_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero in 'Pool<Empty>': 'sizeof T' is 0 there, as 'T' is 'Empty', which is zero-sized
        m %= sizeof T
        return m
    }
}

fn main() -> i32 {
    var a = per<Marker>() + per<u32>()
    var b = guarded<Marker>() + guarded<Empty>() + guarded<u64>()
    var c = value_if<Marker>() + value_if<u16>()
    var d = eval_guarded<Marker>() + eval_guarded<u8>()
    var p = Pool<Empty>()
    var q = Pool<u32>()
    return (a + b + c + d + p.per_line() + q.per_line()) as i32
}
