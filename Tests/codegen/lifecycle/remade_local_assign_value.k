// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// RUN: %t.exe | %FileCheck %s
// Assigning a whole value to a moved-from local builds it in place, and the
// assignment's value is the rebuilt object, as any assignment's is: a
// member read through it, an argument, a copy into another local. The
// local is moved in an earlier statement, on every path or on one path
// only. As a statement the same assignment has no value, in parentheses
// too, and the build warns about nothing. Each value is destroyed once.
// BUILD-NOT: warning
import std::io::println

var live:   i32 = 0
var finals: i32 = 0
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
        finals += 1
        if self.id != 0 {
            live -= 1
        }
    }
}

fn mk(k: i32) -> Res {
    return Res(k)
}

fn take(a: Res) { }
fn id_of(const a: Res) -> i32 {
    return a.id
}

fn member_after_local_move() -> i32 {
    var r = mk(1)
    var x = r
    var n = (r = mk(2)).id
    return n * 10 + x.id + r.id * 100
}

fn member_after_call_move() -> i32 {
    var r = mk(3)
    take(r)
    return (r = mk(4)).id + r.id
}

fn argument(c: bool) -> i32 {
    var r = mk(5)
    if c {
        take(r)
    }

    return id_of((r = mk(6)))
}

fn copy_out() -> i32 {
    var r = mk(1)
    take(r)
    var q = (r = mk(2))
    return q.id * 10 + r.id
}

fn statement() -> i32 {
    var r = mk(7)
    take(r)
    r = mk(8)
    return r.id
}

fn statement_paren() -> i32 {
    var r = mk(7)
    take(r)
    (r = mk(9))
    return r.id
}

fn report(const what: string, v: i32) {
    println(f"{what} {v} live {live}")
}

fn main() -> i32 {
    report("local", member_after_local_move())
    report("call", member_after_call_move())
    report("maybe moved", argument(true))
    report("not moved", argument(false))
    report("copy", copy_out())
    report("statement", statement())
    report("statement paren", statement_paren())
    return 0
}

// CHECK: local 221 live 0
// CHECK-NEXT: call 8 live 0
// CHECK-NEXT: maybe moved 6 live 0
// CHECK-NEXT: not moved 6 live 0
// CHECK-NEXT: copy 20 live 0
// CHECK-NEXT: statement 8 live 0
// CHECK-NEXT: statement paren 9 live 0
