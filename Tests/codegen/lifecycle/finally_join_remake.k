// A whole assignment after a join where one path moved a local and the
// other ended it with `finally()` builds the new value in place on both
// paths: the storage may hold no object, so it is no `op =`
// (classes-lifecycle.mdx, Running cleanup early). The move path's object,
// still there when the move left it (a `@move` parameter, or a type whose
// moves are not destructive), is destroyed first. Either branch order.
//
// Every object counts itself: `made` per value built (a constructor or a
// copy), `gone` per value destroyed, `bad` per destructor run on storage
// already destroyed. A move hands the value on and leaves a shell that
// counts nothing when destroyed. The program checks made == gone, bad == 0.
//
// In a `finally { }` body an assignment after a move of the local is an
// `op =` on the moved-from object, which the local's scope then destroys.
import std::io::println

var made: i32 = 0
var gone: i32 = 0
var bad:  i32 = 0

const LIVE:  i32 = 77
const SHELL: i32 = 1

fn ended(state: i32) {
    if state == LIVE {
        gone += 1
    } else if state != SHELL {
        bad += 1
        println("destructor run on a destroyed object")
    }
}

/// COPY only: its moves are copies, never destructive.
class Cp {
    var id:    i32 = 0
    var state: i32 = 0
    fn Cp(self, id: i32) {
        self.id    = id
        self.state = LIVE
        made += 1
    }
    @copy fn Cp(self, const other: Self) {
        self.id    = other.id
        self.state = LIVE
        made += 1
    }
    fn op finally(self) {
        ended(self.state)
        self.state = 0
    }
}

class Res {
    var id:    i32 = 0
    var state: i32 = 0
    fn Res(self, id: i32) {
        self.id    = id
        self.state = LIVE
        made += 1
    }
    @move fn Res(self, other: Self) {
        self.id     = other.id
        self.state  = other.state
        other.state = SHELL
    }
    fn op finally(self) {
        ended(self.state)
        self.state = 0
    }
}

fn sink_cp(c: Cp) { println(f"sink_cp {c.id}") }

fn take(r: Res) { println(f"take {r.id}") }

fn sink_res(@move r: Res) { println(f"sink_res {r.id}") }

fn cp_move_first(c: bool) {
    var r = Cp(1)
    if c { sink_cp(std::move(r)) } else { r.finally() }
    r = Cp(2)
    println(f"cp_move_first {r.id}")
}

fn cp_finally_first(c: bool) {
    var r = Cp(3)
    if c { r.finally() } else { sink_cp(std::move(r)) }
    r = Cp(4)
    println(f"cp_finally_first {r.id}")
}

fn res_move_first(c: bool) {
    var r = Res(5)
    if c { take(r) } else { r.finally() }
    r = Res(6)
    println(f"res_move_first {r.id}")
}

fn res_move_param_first(c: bool) {
    var r = Res(7)
    if c { sink_res(r) } else { r.finally() }
    r = Res(8)
    println(f"res_move_param_first {r.id}")
}

fn res_in_loop() {
    var r = Res(9)
    for i in 0..4 {
        if i % 2 == 0 { take(r) } else { r.finally() }
        r = Res(10 + i)
    }
    println(f"res_in_loop {r.id}")
}

fn res_moved_then_finally_body() {
    var r = Res(20)
    take(r)
    finally { r = Res(21) }
    println("moved_then_finally_body")
}

fn main() -> i32 {
    cp_move_first(true)
    cp_move_first(false)
    cp_finally_first(true)
    cp_finally_first(false)
    res_move_first(true)
    res_move_first(false)
    res_move_param_first(true)
    res_move_param_first(false)
    res_in_loop()
    res_moved_then_finally_body()
    println(f"made {made} gone {gone} bad {bad}")
    return made - gone + bad
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe > %t.d/out.txt
// RUN: %FileCheck %s --implicit-check-not="destroyed object" < %t.d/out.txt
// CHECK: cp_move_first 2
// CHECK: cp_move_first 2
// CHECK: cp_finally_first 4
// CHECK: cp_finally_first 4
// CHECK: res_move_first 6
// CHECK: res_move_first 6
// CHECK: res_move_param_first 8
// CHECK: res_move_param_first 8
// CHECK: res_in_loop 13
// CHECK: moved_then_finally_body
// CHECK: made [[N:[0-9]+]] gone [[N]] bad 0
