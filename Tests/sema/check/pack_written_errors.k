// Written pack elements: an argument that does not convert to its element,
// and a count that differs from the arguments', are no match for the call.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

fn <...T> count(...xs: T) -> i32 {
    return 1
}

fn <A, ...T> lead(a: A, ...xs: T) -> i32 {
    return 1
}

class Box {
    fn <...T> count(self, ...xs: T) -> i32 {
        return 1
    }
}

class <...E> Row {
    static fn make(...xs: E) -> i32 {
        return 1
    }
}

fn main() -> i32 {
    var wide: i64 = 1
    var b         = Box()
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'count'
    // CHECK-NEXT: cannot convert argument of type 'string' to parameter 'xs' of type 'i32'
    count<i64, i32>(1, "two")
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'count'
    // CHECK-NEXT: cannot convert argument of type 'i64' to parameter 'xs' of type 'i32'
    count<i32>(wide)
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'count'
    // CHECK-NEXT: 'xs' takes 1 argument(s), one for each type given for its pack, and 2 were passed
    count<i32>(1, 2)
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'count'
    // CHECK-NEXT: 'xs' takes 2 argument(s), one for each type given for its pack, and 1 were passed
    count<i32, i32>(1)
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'lead'
    // CHECK-NEXT: cannot convert argument of type 'string' to parameter 'xs' of type 'i32'
    lead<i32, i32>(1, "two")
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'count'
    // CHECK-NEXT: cannot convert argument of type 'string' to parameter 'xs' of type 'i32'
    b.count<i32>("two")
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'make'
    // CHECK-NEXT: cannot convert argument of type 'string' to parameter 'xs' of type 'i32'
    Row<i32>::make("two")
    // CHECK: pack_written_errors.k:[[@LINE+2]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'make'
    // CHECK-NEXT: 'xs' takes 1 argument(s), one for each type given for its pack, and 2 were passed
    Row<i32>::make(1, 2)
    return 0
}
