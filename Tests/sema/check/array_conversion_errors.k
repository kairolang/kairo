// Where `s.to_arr()` and `s as [T; n]` are refused: an element that is not
// Copyable, two constant lengths that differ, a declared length `to_arr()`
// does not take, a place that takes a value, storage with no lowering yet,
// and an ArraySizeError nothing handles.

class Conn {
    var id: i32 = 0
    fn Conn(self) { }
    @copy fn Conn(self, other: Self) = delete
}

fn take(s: [const i32;]) { }
fn three(const a: [i32; 3]) -> i32 {
    return a[0]
}

fn len() -> usize {
    return 3
}

fn <T> unbounded(const s: [const T;]) {
    var a = s.to_arr()
}

fn not_copyable(c: [Conn;], n: usize) panic {
    var a = c.to_arr()
    var b = c as [Conn; n]
    var d = c as [Conn; 2]
}

fn lengths(s: [i32;], n: usize) panic {
    const x           = [1, 2, 3]
    var   a           = x as [i32; 4]
    var   b           = [0u8; 4] as [u8; 8]
    var   c: [i32; 3] = s.to_arr()
    var   d: [i32; n] = s.to_arr()
    const k           = 2
    var   e: [i32; k] = [1, 2, 3]
}

fn values(s: [i32;], n: usize) panic {
    take(s.to_arr())
    var t = (s as [i32; 3], 1)
    for x in s.to_arr() { }
    s.to_arr()
    var    v: [const i32;] = s as [i32; n]
    var    u               = three(s as [i32; 3]) + 1
    static g               = s.to_arr()
    var    w               = s as [i64; 3]
}

fn unhandled(s: [i32;], n: usize) {
    var a           = s as [i32; 3]
    var b: [i32; n] = [1, 2]
    var c           = s as [i32; s.size()]
    var d: [i32; n] = [1; n]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: array_conversion_errors.k:22:13: error [R051E]: 'copy' needs 'T' to implement 'Copyable'
// CHECK: array_conversion_errors.k:26:13: error [SC083E]: 'Conn' is not Copyable; an array built from a sequence copies its elements
// CHECK: array_conversion_errors.k:27:13: error [SC083E]: 'Conn' is not Copyable; an array built from a sequence copies its elements
// CHECK: array_conversion_errors.k:28:13: error [SC083E]: 'Conn' is not Copyable; an array built from a sequence copies its elements
// CHECK: array_conversion_errors.k:33:25: error [SC001E]: '[i32; 3]' cannot become '[i32; 4]': the lengths differ
// CHECK: array_conversion_errors.k:34:25: error [SC079E]: array literal has 4 element(s), but '[u8; 8]' needs 8
// CHECK: array_conversion_errors.k:35:25: error [SC414E]: 's.to_arr()' is '[i32; runtime]' and the target is '[i32; 3]': convert with 's.to_arr() as [i32; 3]', which throws on a length mismatch
// CHECK: array_conversion_errors.k:36:25: error [SC001E]: 's.to_arr()' has the length of what it copies; a declared length takes 'as': write 's.to_arr() as [i32; n]'
// CHECK: array_conversion_errors.k:38:25: error [SC079E]: '[i32; k]' needs 2 elements; the list has 3
// CHECK: array_conversion_errors.k:42:10: error [SC001E]: 's.to_arr()' builds an array in place; it can only initialise an array declaration
// CHECK: array_conversion_errors.k:43:14: error [SC001E]: 's as [i32; 3]' builds an array in place; it can only initialise an array declaration
// CHECK: array_conversion_errors.k:44:14: error [SC001E]: 's.to_arr()' builds an array in place; it can only initialise an array declaration
// CHECK: array_conversion_errors.k:45:5: error [SC001E]: 's.to_arr()' builds an array in place; it can only initialise an array declaration
// CHECK: array_conversion_errors.k:46:30: error [SC001E]: 's as [i32; n]' builds an array in place; it can only initialise an array declaration
// CHECK: array_conversion_errors.k:47:36: error [SC116E]: converting to an array in an argument of a call that is part of a larger expression, or after an argument with an effect, is not yet supported
// CHECK: array_conversion_errors.k:48:30: error [SC116E]: converting to an array in a global, 'static' or 'thread' variable is not yet supported
// CHECK: array_conversion_errors.k:49:30: error [SC027E]: no conversion from '[i32;]' to '[i64; 3]': the elements are copied as they are
// CHECK: array_conversion_errors.k:53:23: error [SC221E]: unhandled panic: this array's length test raises 'ArraySizeError', and 'unhandled' is not marked 'panic'
// CHECK: array_conversion_errors.k:54:23: error [SC221E]: unhandled panic: this array's length test raises 'ArraySizeError', and 'unhandled' is not marked 'panic'
