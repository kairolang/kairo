// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// The last expression of a statement expression, and an `if` arm, that names
// a move-only value moves it into the value: a local of the enclosing body,
// a local of the block, a by-value parameter, the place an assignment stored
// into, and each of these through a generic parameter written or inferred.
// Every value is destroyed once.
import std::io::println

var live: i32 = 0
class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) {
        self.id = id
        live += 1
    }

    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            live -= 1
        }
    }
}

fn mk(k: i32) -> Res {
    return Res(k)
}

fn eat(a: Res) -> i32 {
    return a.id
}

fn take(a: Res) { }

fn outer_local() -> i32 {
    var r = mk(1)
    var s = ({ var k = 1; r })
    return s.id
}

fn block_local() -> i32 {
    var s = ({ var t = mk(2); t })
    return s.id
}

fn into_call() -> i32 {
    var r = mk(3)
    return eat(({ var k = 1; r }))
}

fn by_value(x: Res) -> i32 {
    var s = ({ var k = 1; x })
    return s.id
}

fn assigned() -> i32 {
    var r = mk(4)
    take(r)
    var s = ({ var k = 1; r = mk(5); })
    return s.id
}

fn if_assigned(c: bool) -> i32 {
    var a = mk(6)
    var b = mk(7)
    take(a)
    take(b)
    var s = if (c) => (a = mk(8)) else => (b = mk(9))
    return s.id
}

fn <T> through(x: T) -> T {
    return ({ var k = 1; x })
}

fn <T> either(c: bool, a: T, b: T) -> T {
    return if (c) => (a) else => b
}

fn generic_inferred() -> i32 {
    var t = through(mk(10))
    var u = either(true, mk(11), mk(12))
    return t.id * 100 + u.id
}

fn generic_written() -> i32 {
    var t = through<Res>(mk(13))
    var u = either<Res>(false, mk(14), mk(15))
    return t.id * 100 + u.id
}

fn main() -> i32 {
    println(
        f"locals {outer_local()} {block_local()} {into_call()} {by_value(mk(16))}",
    )

    println(f"assigned {assigned()} {if_assigned(true)} {if_assigned(false)}")
    println(f"generic {generic_inferred()} {generic_written()}")
    println(f"live {live}")
    return 0
}

// CHECK: locals 1 2 3 16
// CHECK: assigned 5 8 9
// CHECK: generic 1011 1315
// CHECK: live 0
