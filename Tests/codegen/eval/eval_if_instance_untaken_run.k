// An instance of a generic has only the `eval if` branches it takes
// (eval.mdx), so what an untaken branch holds is no error of that instance:
// a hole with no formatter, a copy, move or local its type does not allow, a
// list of another length, a pointer difference or division on a zero-sized
// type, a lane form, a second `catch` arm of one type.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=error
// RUN: %t.exe

type Opt = i32?

interface Named {
    fn name(const self) -> i32
}

interface Widens {
    fn op as(const self) -> i64
}

struct Zst { }

class Pin {
    var x: i32 = 0
    fn Pin(self) { }
    fn op finally(self) = delete
}

class Fixed {
    var x: i32 = 0
    fn Fixed(self) { }
    @copy fn Fixed(self, const other: Self) = delete
    @move fn Fixed(self, other: Self) = delete
}

class Mv {
    var x: i32 = 0
    fn Mv(self) { }
    @move fn Mv(self, other: Self) {
        self.x = other.x
    }
}

class Tag impl Named, Widens {
    var x: i32 = 7
    fn Tag(self) { }
    fn name(const self) -> i32 {
        return self.x
    }

    fn op as(const self) -> i64 {
        return self.x
    }
}

struct Err { var n: i32 }
struct Err2 { var n: i32 }

// # holes

fn <T> hole(const x: T) -> string {
    eval if __builtin_is_same<T, i32?>() {
        return "nullable"
    } else {
        return f"{x}"
    }
}

fn <T> hole_typeof(const x: T) -> string {
    eval if typeof T == Opt {
        return "nullable"
    } else {
        return f"{x}"
    }
}

fn <T> hole_else_if(const x: T) -> string {
    eval if __builtin_is_same<T, i64>() {
        return "i64"
    } else if __builtin_is_same<T, i32?>() {
        return "nullable"
    } else {
        return f"{x}"
    }
}

fn <T> hole_else_eval_if(const x: T) -> string {
    eval if __builtin_is_same<T, i32?>() {
        return "nullable"
    } else eval if __builtin_is_same<T, i64>() {
        return "i64"
    } else {
        return f"{x}"
    }
}

fn <T> hole_nested(const x: T) -> string {
    eval if !__builtin_is_same<T, i32?>() {
        eval if __builtin_is_same<T, i64>() {
            return "i64"
        } else {
            return f"{x}"
        }
    } else {
        eval if __builtin_is_same<T, i64>() {
            return f"{x}"
        } else {
            return "nullable"
        }
    }
}

// the typeof in the branch is only T's again
fn <T> typeof_inside(const x: T) -> i32 {
    eval if __builtin_is_same<T, i32?>() {
        return 1
    } else {
        eval if typeof T == i64 {
            return 2
        } else {
            return 3
        }
    }
}

class <T> Box {
    var v: T
    fn Box(self, @move v: T) {
        self.v = v
    }

    fn text(const self) -> string {
        eval if __builtin_is_same<T, i32?>() {
            return "nullable"
        } else {
            return f"{self.v}"
        }
    }
}

// # a method call, a cast and an operator of a bound the type lacks

fn <T> named(const x: T) -> i32 {
    eval if T impl Named {
        return x.name()
    } else {
        return -1
    }
}

fn <T> widened(const x: T) -> i64 {
    eval if T impl Widens {
        return x as i64
    } else {
        return -1
    }
}

fn <T> size_div() -> usize {
    eval if sizeof T == 0 {
        return 0
    } else {
        return 64 / sizeof T
    }
}

// # values

fn <T> local(p: *T) -> i32 {
    eval if __builtin_is_same<T, Pin>() {
        return 1
    } else {
        var t: T = *p
        return 2
    }
}

fn <T> moved(p: *T) -> i32 {
    eval if __builtin_is_same<T, Fixed>() {
        return 1
    } else {
        var t: T = *p
        return 2
    }
}

fn <T> reused(x: T) -> i32 {
    eval if __builtin_is_same<T, Mv>() {
        return 1
    } else {
        var a = x
        var b = x
        return 2
    }
}

fn <T> const_copy(const x: T) -> i32 {
    eval if __builtin_is_same<T, Mv>() {
        return 1
    } else {
        var a = x
        return 2
    }
}

fn <T> binder(v: *[T; 2], other: *T) -> i32 {
    eval if __builtin_is_same<T, Mv>() {
        return 1
    } else {
        for x in *v {
            x = *other
        }

        return 2
    }
}

fn <eval N: usize> list() -> i32 {
    eval if N == 2 {
        var a: [i32; N] = [1, 2]
        return a[1]
    } else if N == 3 {
        var a: [i32; N] = [1, 2, 3]
        return a[2]
    } else {
        return 0
    }
}

fn <T> diff(p: unsafe *T, q: unsafe *T) -> isize {
    eval if sizeof T == 0 {
        return -1
    } else {
        return p - q
    }
}

fn <T> lanes(x: T) -> i32 {
    eval if __builtin_is_same<T, i32>() {
        return 1
    } else {
        var sum = __builtin_simd_reduce_add(x)
        return 2
    }
}

fn <T> boom(x: T, f: bool) panic -> i32 {
    if f {
        panic x
    }

    panic Err2 { n: 9 }
}

fn <T> arms(x: T, f: bool) -> i32 {
    eval if __builtin_is_same<T, Err2>() {
        return try boom(x, f) catch e: T => 1 catch => 5
    } else {
        return try boom(x, f) catch e: T => 3 catch e: Err2 => 4
    }
}

fn main() -> i32 {
    var n: i32? = 3
    if hole(n) != "nullable" || hole(5) != "5" {
        return 1
    }

    if hole_typeof(n) != "nullable" || hole_typeof(5) != "5" {
        return 2
    }

    if hole_else_if(n) != "nullable" || hole_else_if(5) != "5" {
        return 3
    }

    if hole_else_eval_if(n) != "nullable" || hole_else_eval_if(5) != "5" {
        return 4
    }

    if hole_nested(n) != "nullable" || hole_nested(5) != "5" {
        return 5
    }

    if typeof_inside(n) != 1 || typeof_inside(5 as i64) != 2 {
        return 6
    }

    var b  = Box<i32?>(null)
    var b2 = Box<i32>(5)
    if b.text() != "nullable" || b2.text() != "5" {
        return 7
    }

    var tag = Tag()
    if named(n) != -1 || named(tag) != 7 {
        return 8
    }

    if widened(n) != -1 || widened(tag) != 7 {
        return 9
    }

    if size_div<Zst>() != 0 || size_div<u32>() != 16 {
        return 10
    }

    var *pin = @create Pin()
    var i    = 4
    if local(&*pin) != 1 || local(&i) != 2 {
        return 11
    }

    var fx = Fixed()
    if moved(&fx) != 1 || moved(&i) != 2 {
        return 12
    }

    if reused(Mv()) != 1 || reused(4) != 2 {
        return 13
    }

    var mv = Mv()
    if const_copy(mv) != 1 || const_copy(4) != 2 {
        return 14
    }

    var ms: [Mv; 2]  = [Mv(), Mv()]
    var is: [i32; 2] = [1, 2]
    if binder(&ms, &mv) != 1 || binder(&is, &i) != 2 {
        return 15
    }

    if list<2>() != 2 || list<3>() != 3 || list<4>() != 0 {
        return 16
    }

    if lanes(9) != 1 {
        return 17
    }

    if arms(Err { n: 1 }, true) != 3 || arms(Err2 { n: 1 }, false) != 1 {
        return 18
    }

    var z = Zst{}
    unsafe {
        var unsafe *pz = &z as unsafe *Zst
        var unsafe *pi = &is[0] as unsafe *i32
        if diff(pz, pz) != -1 || diff(pi + 1, pi) != 1 {
            return 19
        }
    }

    return 0
}
