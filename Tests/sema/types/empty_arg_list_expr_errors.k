// A written `<>` in an expression is an argument list: a type that needs an
// argument refuses it, and so does a type parameter, in a function body or a
// method of a generic type. A value parameter followed by `<` compares.

struct <T> Box { pub var v: T }

fn f() -> i32 {
    var c = Box<>{ v: 2 }
    return c.v
}

fn <T> h() -> i32 {
    var a = T<>()
    var b = T<i32>()
    return 0
}

class <U> W {
    pub var n: i32

    fn m(self) -> i32 {
        var x = U<>()
        return self.n
    }
}

fn <eval N: i32> small() -> bool {
    return N < 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=S052E --implicit-check-not=S049E
// CHECK-DAG: empty_arg_list_expr_errors.k:8:13: error [R032E]: 'Box' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: empty_arg_list_expr_errors.k:13:13: error [R032E]: 'T' is not generic and takes no generic arguments
// CHECK-DAG: empty_arg_list_expr_errors.k:14:13: error [R032E]: 'T' is not generic and takes no generic arguments
// CHECK-DAG: empty_arg_list_expr_errors.k:22:17: error [R032E]: 'U' is not generic and takes no generic arguments
// CHECK-NOT: empty_arg_list_expr_errors.k:28:{{.*}}error
