// A repeat or a declared array whose element size depends on a type
// parameter is checked at each instance: SC498E at the length, naming the
// instance. An instance whose elements are small enough is no error.

fn <T> mk(x: T) -> usize {
// CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [SC498E]: in '{{[^']*}}': an array of 576460752303423488 elements, each at least 8 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var r = [x; 576460752303423488]
    return 0
}

class <T> Holder {
// CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [SC498E]: in '{{[^']*}}': an array of 576460752303423488 elements, each at least 8 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
    var f: [T; 576460752303423488]

    fn run(self) -> usize {
// CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [SC498E]: in '{{[^']*}}': an array of 576460752303423488 elements, each at least 8 bytes, is larger than the largest object on {{[^,]*}}, 2305843009213693951 bytes
        var l: [T; 576460752303423488]
        return 0
    }
}

fn main() -> i32 {
    mk(5i64)
    mk(5u8)
    var h: Holder<i64>
    var k: Holder<u8>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
