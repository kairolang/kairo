// An integer `/` or `%` whose divisor is 0 at compile time does not
// compile (SC470E): a literal, a `const` or `eval` value, arithmetic that
// folds to 0, `sizeof` of a zero-sized type, in every form of the operator
// and in a file-scope initializer. A divisor not known until run time, a
// nonzero constant, a float divisor and code an `eval if` folded away
// report nothing. zero_divisor_instance.k has the generic side.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC470E

const Z: i32 = 0
eval EZ: i32 = 0
const TWO: i32 = 2

struct Marker { }

// CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
const AT_FILE: i32 = 64 / 0

// CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero: the divisor is 0
var at_file_var: i32 = 7 % Z

fn literals(a: i32) -> i32 {
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
    var b = a / 0
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero: the divisor is 0
    var c = a % 0
    return b + c
}

fn named(a: i32) -> i32 {
    // CHECK: zero_divisor.k:[[@LINE+2]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
    // CHECK: zero_divisor.k:9:{{[0-9]+}}: note {{.*}}'Z' is declared here
    var b = a / Z
    // CHECK: zero_divisor.k:[[@LINE+2]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero: the divisor is 0
    // CHECK: zero_divisor.k:10:{{[0-9]+}}: note {{.*}}'EZ' is declared here
    var c = a % EZ
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
    var d = a / (TWO - 2)
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
    var e = a / (3 * Z + (1 << 4) - 16)
    return b + c + d + e
}

fn compound(a: u32) -> u32 {
    var x = a
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: the divisor is 0
    x /= 0
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero: the divisor is 0
    x %= (TWO - 2) as u32
    return x
}

fn zero_sized(n: usize) -> usize {
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer division by zero: 'sizeof Marker' is 0, as 'Marker' is zero-sized
    var per = n / sizeof Marker
    // CHECK: zero_divisor.k:[[@LINE+1]]:{{[0-9]+}}: error [SC470E]: integer remainder by zero: 'sizeof [u64; 0]' is 0
    var rem = n % sizeof [u64; 0]
    return per + rem
}

// A branch on `sizeof X == 0` leaves the division out where X is zero-sized.
fn zero_sized_guarded(n: usize) -> usize {
    if sizeof Marker == 0 {
        return 0
    }

    return n / sizeof Marker
}

fn zero_sized_value_if(n: usize) -> usize {
    return if (sizeof Marker == 0) => (0) else => n / sizeof Marker
}

// An `eval if` folded away is not code.
eval if EZ != 0 {
    const NEVER: i32 = 64 / EZ
}

fn folded(a: i32) -> i32 {
    eval if EZ == 1 {
        return a / EZ
    }

    return a
}

// Not known at compile time, nonzero, or a float: nothing.
fn runtime(a: i32, b: i32) -> i32 {
    var z = 0
    return a / b + a % z + a / TWO + a % (TWO - 1) + a / sizeof u8 as i32
}

fn floats(a: f64) -> f64 {
    return a / 0.0 + a / 0 + 1.0 / (0 as f64)
}
