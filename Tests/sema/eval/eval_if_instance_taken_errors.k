// What an instance's own branch of an `eval if` holds is still an error of
// that instance, at its use; the branch it leaves out is not
// (Tests/codegen/eval/eval_if_instance_untaken_run.k), nor is it an error of
// the instances that leave this one out. Code after the `eval if` is every
// instance's.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class Pin {
    var x: i32 = 0
    fn Pin(self) { }
    fn op finally(self) = delete
}

class Mv {
    var x: i32 = 0
    fn Mv(self) { }
    @move fn Mv(self, other: Self) {
        self.x = other.x
    }
}

fn <T> hole(const x: T) -> string {
    eval if __builtin_is_same<T, i64>() {
        return "i64"
    } else if __builtin_is_same<T, i32?>() {
        return f"{x}"
    } else {
        return "other"
    }
}

fn <T> after(const x: T) -> string {
    eval if __builtin_is_same<T, i32?>() {
        return "nullable"
    }

    return f"{x}"
}

fn <T> nested(const x: T) -> string {
    eval if !__builtin_is_same<T, i64>() {
        eval if __builtin_is_same<T, i32?>() {
            return f"{x}"
        } else {
            return "other"
        }
    } else {
        return "i64"
    }
}

fn <T> local(p: *T) -> i32 {
    eval if __builtin_is_same<T, i32>() {
        return 1
    } else {
        var t: T = *p
        return 2
    }
}

fn <T> reused(x: T) -> i32 {
    eval if __builtin_is_same<T, i32>() {
        return 1
    } else {
        var a = x
        var b = x
        return 2
    }
}

fn <T> copied(const x: T) -> i32 {
    eval if __builtin_is_same<T, i32>() {
        return 1
    } else {
        var a = x
        return 2
    }
}

fn <eval N: usize> list() -> i32 {
    eval if N == 2 {
        var a: [i32; N] = [1, 2, 3]
        return a[0]
    } else {
        return 0
    }
}

fn main() -> i32 {
    var n: i32? = 3
    var i       = 4
    hole(i)
    hole(4 as i64)
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type 'i32?' has no formatter yet
    hole(n)
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type 'i32?' has no formatter yet
    after(n)
    nested(i)
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type 'i32?' has no formatter yet
    nested(n)

    var *pin = @create Pin()
    local(&i)
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC486E]: in 'local<Pin>', variable 't' holds a 'Pin' by value
    local(pin)
    var mv = Mv()
    copied(i)
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC182E]: cannot copy a value of type 'Mv' in 'copied<Mv>'
    copied(mv)
    reused(i)
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC052E]: 'x' is used after being moved in 'reused<Mv>'
    reused(Mv())
    list<4>()
    // CHECK-DAG: eval_if_instance_taken_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC079E]: array literal has 3 element(s), but '[i32; 2]' needs 2
    list<2>()
    return 0
}
