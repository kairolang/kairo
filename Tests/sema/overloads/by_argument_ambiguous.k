// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// Comparing argument by argument orders no two conversions of a Kairo set and
// decides nothing when each overload is better on an argument of its own.

ffi "c++" import "./by_argument_ambiguous.hh"

fn lit(x: i32) -> i32 {
    return 1
}

fn lit(x: f64) -> i32 {
    return 2
}

fn cross(x: i32, y: i32?) -> i32 {
    return 1
}

fn cross(x: i32?, y: i32) -> i32 {
    return 2
}

fn wider(x: i32) -> i32 {
    return 1
}

fn wider(x: i64) -> i32 {
    return 2
}

class Obj {
    fn cross(self, x: i32, y: i32?) -> i32 {
        return 1
    }

    fn cross(self, x: i32?, y: i32) -> i32 {
        return 2
    }
}

fn calls(n: i32, s: i16, o: *Obj) {
    // CHECK: by_argument_ambiguous.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'lit' is ambiguous
    lit(1)
    // CHECK: by_argument_ambiguous.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'cross' is ambiguous
    cross(n, n)
    // i16 to i32 is no better than i16 to i64 between two Kairo functions
    // CHECK: by_argument_ambiguous.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'wider' is ambiguous
    wider(s)
    // CHECK: by_argument_ambiguous.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'cross' is ambiguous
    o->cross(n, n)
    // CHECK: by_argument_ambiguous.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'each' is ambiguous
    each(n, n)
    // CHECK: by_argument_ambiguous.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'conv' is ambiguous
    conv(n, n)
}
