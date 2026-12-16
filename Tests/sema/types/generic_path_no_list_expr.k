class <U> Box {
    pub var v: U

    static fn sz() -> i32 {
        return 4
    }

    eval static fn n() -> usize {
        return 3
    }

    fn own(self) -> i32 {
        var a: [i32; Box::n()]
        return Box::sz() + a.size() as i32
    }
}

extend <U> Box<U> {
    fn more(self) -> i32 {
        return Box::sz() + 1
    }
}

class <T> Outer {
    class <V> Gin {
        pub var v: V

        fn Gin(self, v: V) {
            self.v = v
        }

        static fn sz() -> i32 {
            return 8
        }

        fn again(self) -> i32 {
            var g = Outer<i32>::Gin(4)
            return Outer::Gin::sz()
        }
    }
}

type <W> BoxOf = Box<W>

fn <T> in_generic() -> i32 {
    return Box::sz()
}

fn main() -> i32 {
    var a                  = Box::sz()
    var b                  = Outer<i32>::Gin::sz()
    var c                  = Outer<i32>::Gin(4)
    var d                  = BoxOf::sz()
    var e: [i32; Box<i32>::n()]
    return a + b + d
}

// A generic record or alias named with no generic argument list before a
// `::` in an expression names no instance, and neither does a generic
// record named through an instance before a `::` (`Outer<i32>::Gin::sz()`):
// R032E, as in a type position (`var g: Box`), in a computed value's path
// too. Inside a body of the record's own (the class, an `extend` of it) the
// bare name is the current instance, as `Self` is there (lines 13, 14 and
// 20). A construction through an instance infers the class's arguments, as
// any construction does: `Outer<i32>::Gin(4)` is `Outer<i32>::Gin<i32>(4)`
// (lines 37 and 52), in Gin's own body too.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: generic_path_no_list_expr.k:38:{{[0-9]+}}: error [R032E]: 'Gin' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: generic_path_no_list_expr.k:46:12: error [R032E]: 'Box' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: generic_path_no_list_expr.k:50:30: error [R032E]: 'Box' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: generic_path_no_list_expr.k:51:{{[0-9]+}}: error [R032E]: 'Gin' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: generic_path_no_list_expr.k:53:30: error [R032E]: 'BoxOf' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: note [R032N]: declared here

// Exactly those five: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-5: error [
// COUNT-NOT: error [
