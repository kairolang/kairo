// The name of an overloaded or generic function has no one type, so `typeof`
// of it in a type is SC094E with a note at each candidate, as `var g = f` is.

fn f(x: i32) -> i32 { return x }

fn f(x: i64) -> i64 { return x }

fn <T> id(x: T) -> T { return x }

fn main() -> i32 {
    var a: typeof f = f
    var b: typeof id = id
    return 0
}
// CHECK-DAG: typeof_function_name_errors.k:[[#@LINE-4]]:{{[0-9]+}}: error [SC094E]: 'f' names an overloaded function, not a value; call it
// CHECK-DAG: typeof_function_name_errors.k:[[#@LINE-12]]:4: note [I900N]: 'f' is declared here
// CHECK-DAG: typeof_function_name_errors.k:[[#@LINE-11]]:4: note [I900N]: 'f' is declared here
// CHECK-DAG: typeof_function_name_errors.k:[[#@LINE-6]]:{{[0-9]+}}: error [SC094E]: 'id' is a generic function; it is a value only as one instance, with every generic argument written

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="SC270E"
