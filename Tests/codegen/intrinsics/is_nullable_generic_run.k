// `__builtin_is_nullable<T>()` in the condition of an `eval if` of a generic
// body is decided for each instance, as `__builtin_is_same<T, U>()` is, and
// only the taken branch is instantiated (eval.mdx): each branch holds a nested
// `eval if` on the opposite answer with a `compile_error!` in it, which an
// instance reaches only if the outer condition was decided wrongly for it.
// The type is written (`show<i32?>(a)`) and deduced (`show(a)`, and a T that
// sits inside the `T?` of a parameter), in a function and in a method of a
// generic class.

import std::io::*

struct Pt { var x: i32 }

fn <T> show(const x: T) -> string {
    eval if __builtin_is_nullable<T>() {
        eval if !__builtin_is_nullable<T>() {
            compile_error!("a plain type took the nullable branch")
        }

        return "nullable"
    } else {
        eval if __builtin_is_nullable<T>() {
            compile_error!("a nullable took the plain branch")
        }

        return "plain"
    }
}

fn <T> inner(const x: T?) -> string {
    eval if __builtin_is_nullable<T>() {
        return "nested"
    } else {
        return "flat"
    }
}

// the query's own argument is a nullable of a parameter: true for every T
fn <T> always(const x: T) -> string {
    eval if __builtin_is_nullable<T?>() {
        return "always"
    } else {
        compile_error!("T? is a nullable")
        return "never"
    }
}

fn <T> wrap(v: T) -> T? { return v }

class <T> Holder {
    var v: T

    fn Holder(self, v: T) {
        self.v = v
    }

    fn kind(const self) -> string {
        eval if __builtin_is_nullable<T>() {
            return "holds a nullable"
        } else {
            return "holds a plain"
        }
    }
}

fn main() -> i32 {
    var a: i32 = 1
    var b: i32? = 2
    var c: i32? = null
    var s: string? = null
    var p: *i32? = &a
    var q: *i32 = &a
    var pt = Pt { x: 3 }

    println(show(a))
    println(show(b))
    println(show(c))
    println(show(s))
    println(show(p))
    println(show(q))
    println(show(pt))
    println(show<i32?>(b))
    println(show<i32>(a))

    var n? = wrap(b)
    println(show(n))
    println(inner(b))
    println(inner(n))

    println(always(a))
    println(always(pt))
    println(always(b))

    println(Holder(a).kind())
    println(Holder(b).kind())
    println(Holder<string?>(s).kind())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --check-prefix=BUILD
// RUN: %t.exe | %FileCheck %s --match-full-lines
// BUILD-NOT: error
// CHECK: plain
// CHECK-NEXT: nullable
// CHECK-NEXT: nullable
// CHECK-NEXT: nullable
// CHECK-NEXT: nullable
// CHECK-NEXT: plain
// CHECK-NEXT: plain
// CHECK-NEXT: nullable
// CHECK-NEXT: plain
// CHECK-NEXT: nullable
// CHECK-NEXT: flat
// CHECK-NEXT: nested
// CHECK-NEXT: always
// CHECK-NEXT: always
// CHECK-NEXT: always
// CHECK-NEXT: holds a plain
// CHECK-NEXT: holds a nullable
// CHECK-NEXT: holds a nullable
