// An empty generic argument list `<>` is checked against the parameters like
// any other list: a type that needs an argument, or has no generic
// parameters, refuses it. A type pack that is not the last generic
// parameter of a primary is refused at the declaration.

struct <T> Box { pub var v: T }
struct Plain { pub var n: i32 }

fn f(a: Box<>, b: Plain<>) -> i32 {
    var c = Box<>{ v: 2 }
    return c.v
}

struct <...A, B> Lead { pub var b: B }
class <...A, B> Klass { }
enum <...E, T> Out { Ok { v: T } }
type <...A, B> Al = B

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: S049E
// CHECK-DAG: empty_arg_list_errors.k:9:9: error [R032E]: 'Box' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: empty_arg_list_errors.k:9:19: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: empty_arg_list_errors.k:10:13: error [R032E]: 'Box' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: empty_arg_list_errors.k:14:{{[0-9]+}}: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: empty_arg_list_errors.k:14:1: note [SC116N]: 'Lead' has no instance; declare the pack last
// CHECK-DAG: empty_arg_list_errors.k:15:{{[0-9]+}}: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: empty_arg_list_errors.k:15:1: note [SC116N]: 'Klass' has no instance; declare the pack last
// CHECK-DAG: empty_arg_list_errors.k:16:{{[0-9]+}}: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: empty_arg_list_errors.k:17:{{[0-9]+}}: error [SC116E]: a generic type whose type pack is not its last generic parameter is not yet supported
