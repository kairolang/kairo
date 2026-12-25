// A generic that the taken branch of an `eval if` calls is checked like any other
// instance: a hole with no formatter, an array literal of the wrong length and a
// division by a size of zero are errors at the use that makes the outer
// instance, with a note per hop. What only an untaken branch calls is not asked.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s --implicit-check-not="error ["

struct Zst { }

union Bits {
    var i: i32
    var f: f32
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <T> through(const x: T) -> string {
    eval if __builtin_is_same<T, i32>() {
        return "i32"
    } else {
        return show<T>(x)
    }
}

fn <T> then_branch(const x: T) -> string {
    eval if !__builtin_is_union<T>() {
        return show(x)
    }

    return "union"
}

fn <T> else_if(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else if __builtin_is_integral<T>() || __builtin_is_enum<T>() {
        return "integer"
    } else {
        return show(x)
    }
}

fn <T> nested(const x: T) -> string {
    eval if !__builtin_is_pointer<T>() && !__builtin_is_nullable<T>() {
        eval if __builtin_is_enum<T>() {
            return "enum"
        } else {
            return show(x)
        }
    } else {
        return "pointer"
    }
}

fn <T> two_levels(const x: T) -> string {
    eval if __builtin_is_floating_point<T>() {
        return "float"
    } else {
        return through(x)
    }
}

fn <T> after(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        eval if __builtin_is_pointer<T>() {
            return "pointer"
        }

        return show(x)
    }
}

fn <T> may_panic(const x: T) panic -> string {
    eval if __builtin_is_union<T>() {
        panic ("union")
    } else {
        const n = sizeof T + 1
        return show(x)
    }
}

fn <T> direct(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        return f"{x}"
    }
}

fn <T> plain_then_branch(const x: T) -> string {
    return direct(x)
}

class Printer {
    fn Printer(self) { }

    fn <T> text(const self, const x: T) -> string {
        eval if __builtin_is_union<T>() {
            return "union"
        } else {
            return show(x)
        }
    }
}

extend Printer {
    fn <T> print(const self, const x: T) -> string {
        eval if __builtin_is_union<T>() {
            return "union"
        } else {
            return show(x)
        }
    }
}

fn <T> untaken(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return show(x)
    } else {
        return "other"
    }
}

fn <T> undecided(const x: T) -> string {
    eval if sizeof T == 64 {
        return show(x)
    } else {
        return "other"
    }
}

fn <eval N: usize> three() -> i32 {
    var a: [i32; N] = [1, 2, 3]
    return a[0]
}

fn <T, eval N: usize> list() -> i32 {
    eval if __builtin_is_union<T>() {
        return 0
    } else {
        return three<N>()
    }
}

fn <T> per(n: usize) -> usize {
    return n / sizeof T
}

fn <T, U> count(n: usize) -> usize {
    eval if __builtin_is_union<T>() {
        return 0
    } else {
        return per<U>(n)
    }
}

fn main() -> i32 {
    const a: [u8; 1]  = [65]
    const b: [u8; 2]  = [65, 66]
    const c: [u8; 3]  = [65, 66, 67]
    const d: [u8; 4]  = [65, 66, 67, 68]
    const e: [i32; 2] = [1, 2]
    const g: [i32; 3] = [1, 2, 3]
    const i: [i64; 1] = [1]
    const j: [i64; 2] = [1, 2]
    const k: [i64; 3] = [1, 2, 3]
    const l: [i64; 4] = [1, 2, 3, 4]
    const m: [f64; 2] = [1.0, 2.0]
    const o: [u16; 1] = [1]

    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+4]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u8; 1]' has no formatter
    // CHECK-DAG: format_hole_eval_if_instance.k:16:{{[0-9]+}}: note [I900N]: this hole is '{{.*}}', which is '{{.*}}[u8; 1]' in 'show<{{.*}}[u8; 1]>'
    // CHECK-DAG: format_hole_eval_if_instance.k:23:{{[0-9]+}}: note [I900N]: in instantiation of 'show<{{.*}}[u8; 1]>' required here
    through(4)
    through(a)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u8; 2]' has no formatter
    then_branch(b)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u8; 3]' has no formatter
    else_if(c)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u8; 4]' has no formatter
    nested(d)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i32; 2]' has no formatter
    two_levels(e)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i32; 3]' has no formatter
    after(g)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i64; 1]' has no formatter
    direct(i)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[f64; 2]' has no formatter
    plain_then_branch(m)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+2]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i64; 2]' has no formatter
    try {
        may_panic(j)
    } catch { }

    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i64; 3]' has no formatter
    Printer().text(k)
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[i64; 4]' has no formatter
    Printer().print(l)

    // the other checks of an instance
    list<[u8; 2], 3>()
    // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC079E]: array literal has 3 element(s), but '[i32; 4]' needs 4
    list<[u8; 2], 4>()
    count<[u8; 2], i32>(8)
    // CHECK-DAG: error [SC470E]: integer division by zero in 'per<Zst>'
    count<[u8; 2], Zst>(8)

    // The rule is the function's: a use a run-time condition keeps from running
    // is refused in each form, the hole itself, the call and the call behind a
    // branch.
    if a[0] == 0 {
        // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u16; 1]' has no formatter; format its elements
        const p = f"{o}"
        // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u16; 1]' has no formatter; format its elements
        show(o)
        // CHECK-DAG: format_hole_eval_if_instance.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '{{(const )?}}[u16; 1]' has no formatter; format its elements
        then_branch(o)
    }

    // no such call in the branch taken
    untaken(m)
    undecided(m)
    direct(Bits { i: 1 })
    direct(4)
    return 0
}
