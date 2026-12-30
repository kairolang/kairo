// A written move takes a field of its source and gives its own field of that
// name another value. The source still holds the value it took, so what the call
// passed ends, also where the operand was bound to a local ahead of the call
// because a later operand is a call.

import std::io::println

var made:  [i32; 16] = [0; 16]
var ended: [i32; 16] = [0; 16]
var last:  i32       = 0

fn mk() -> i32 {
    last += 1
    made[last] += 1
    return last
}

/// An object 0 is none.
fn end(id: i32) {
    if id > 0 {
        ended[id] += 1
    }
}

@no_inline fn two() -> i32 {
    return 2
}

/// Each object made since the last row that did not end once.
fn row(const name: string) {
    var s: string = ""
    for var i: i32 = 1; i <= last; ++i {
        if ended[i] != made[i] {
            s += f" object {i} ended {ended[i]} times"
        }

        made[i]  = 0
        ended[i] = 0
    }

    last = 0
    if s.size() == 0 {
        s = " ok"
    }

    println(f"{name}:{s}")
}

fn twin(n: i32) -> i32 {
    return mk()
}

fn anew(@inout n: i32) {
    n = mk()
}

class Made {
    pub var id: i32
    pub var n:  i32 = 0

    fn Made(self) {
        self.id = mk()
    }

    @move fn Made(self, other: Self) {
        self.id = other.id
        self.id = mk()
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_made(p: Made, k: i32) -> i32 {
    return p.id + k
}

fn take_made(p: Made, k: i32) -> i32 {
    return look_made(p, two()) + k
}

class Doubled {
    pub var id: i32
    pub var n:  i32 = 0

    fn Doubled(self) {
        self.id = mk()
    }

    @move fn Doubled(self, other: Self) {
        self.id = other.id
        self.id = twin(self.id)
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_doubled(p: Doubled, k: i32) -> i32 {
    return p.id + k
}

fn take_doubled(p: Doubled, k: i32) -> i32 {
    return look_doubled(p, two()) + k
}

class Branch {
    pub var id: i32
    pub var n:  i32 = 0

    fn Branch(self) {
        self.id = mk()
    }

    @move fn Branch(self, other: Self) {
        self.id = other.id
        if self.id > 0 {
            self.id = mk()
        }
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_branch(p: Branch, k: i32) -> i32 {
    return p.id + k
}

fn take_branch(p: Branch, k: i32) -> i32 {
    return look_branch(p, two()) + k
}

class Loop {
    pub var id: i32
    pub var n:  i32 = 0

    fn Loop(self) {
        self.id = mk()
    }

    @move fn Loop(self, other: Self) {
        self.id = other.id
        for var i: i32 = 0; i < 1; ++i {
            self.id = mk()
        }
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_loop(p: Loop, k: i32) -> i32 {
    return p.id + k
}

fn take_loop(p: Loop, k: i32) -> i32 {
    return look_loop(p, two()) + k
}

class Lent {
    pub var id: i32
    pub var n:  i32 = 0

    fn Lent(self) {
        self.id = mk()
    }

    @move fn Lent(self, other: Self) {
        self.id = other.id
        anew(&self.id)
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_lent(p: Lent, k: i32) -> i32 {
    return p.id + k
}

fn take_lent(p: Lent, k: i32) -> i32 {
    return look_lent(p, two()) + k
}

class Pointer {
    pub var id: i32
    pub var n:  i32 = 0

    fn Pointer(self) {
        self.id = mk()
    }

    @move fn Pointer(self, other: Self) {
        var *q = &self.id
        self.id = other.id
        *q      = mk()
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_pointer(p: Pointer, k: i32) -> i32 {
    return p.id + k
}

fn take_pointer(p: Pointer, k: i32) -> i32 {
    return look_pointer(p, two()) + k
}

class Method {
    pub var id: i32
    pub var n:  i32 = 0

    fn Method(self) {
        self.id = mk()
    }

    @move fn Method(self, other: Self) {
        self.id = other.id
        self.renew()
    }

    fn op finally(self) {
        end(self.id)
    }

    fn renew(self) {
        self.id = mk()
    }
}

fn look_method(p: Method, k: i32) -> i32 {
    return p.id + k
}

fn take_method(p: Method, k: i32) -> i32 {
    return look_method(p, two()) + k
}

class Handed {
    pub var id: i32
    pub var n:  i32 = 0

    fn Handed(self) {
        self.id = mk()
    }

    @move fn Handed(self, other: Self) {
        self.id = other.id
        renew_handed(&self)
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_handed(p: Handed, k: i32) -> i32 {
    return p.id + k
}

fn take_handed(p: Handed, k: i32) -> i32 {
    return look_handed(p, two()) + k
}

class Late {
    pub var id: i32
    pub var n:  i32 = 0

    fn Late(self) {
        self.id = mk()
    }

    @move fn Late(self, other: Self) {
        finally {
            self.id = mk()
        }

        self.id = other.id
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_late(p: Late, k: i32) -> i32 {
    return p.id + k
}

fn take_late(p: Late, k: i32) -> i32 {
    return look_late(p, two()) + k
}

class Closure {
    pub var id: i32
    pub var n:  i32 = 0

    fn Closure(self) {
        self.id = mk()
    }

    @move fn Closure(self, other: Self) {
        self.id = other.id
        var f = fn ()|*| {
            self.id = mk()
        }

        f()
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_closure(p: Closure, k: i32) -> i32 {
    return p.id + k
}

fn take_closure(p: Closure, k: i32) -> i32 {
    return look_closure(p, two()) + k
}

class Moved {
    pub var id:   i32
    pub var n:    i32 = 0
    pub var from: i32 = 0

    fn Moved(self) {
        self.id = mk()
    }

    @move fn Moved(self, other: Self) {
        self.from = other.id
        self.id   = mk()
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_moved(p: Moved, k: i32) -> i32 {
    return p.id + k
}

fn take_moved(p: Moved, k: i32) -> i32 {
    return look_moved(p, two()) + k
}

class Shared {
    pub var id: i32
    pub var n:  i32 = 0

    fn Shared(self) {
        self.id = mk()
    }

    @move fn Shared(self, other: Self) {
        self.id = other.id
        var s = &self
        s->id = mk()
    }

    fn op finally(self) {
        end(self.id)
    }
}

fn look_shared(p: Shared, k: i32) -> i32 {
    return p.id + k
}

fn take_shared(p: Shared, k: i32) -> i32 {
    return look_shared(p, two()) + k
}

class Many {
    pub var ids: [i32; 2] = [0; 2]

    fn Many(self) {
        self.ids[0] = mk()
        self.ids[1] = mk()
    }

    @move fn Many(self, other: Self) {
        self.ids = other.ids
        for *x in self.ids {
            *x = mk()
        }
    }

    fn op finally(self) {
        end(self.ids[0])
        end(self.ids[1])
    }
}

fn look_many(p: Many, k: i32) -> i32 {
    return p.ids[0] + k
}

class Num {
    pub var id: i32 = 0

    fn Num(self) { }

    fn renew(self) {
        self.id = mk()
    }
}

class Deep {
    pub var num: Num

    fn Deep(self) {
        self.num.id = mk()
    }

    @move fn Deep(self, other: Self) {
        self.num    = other.num
        self.num.id = mk()
    }

    fn op finally(self) {
        end(self.num.id)
    }
}

fn look_deep(p: Deep, k: i32) -> i32 {
    return p.num.id + k
}

class Whole {
    pub var num: Num

    fn Whole(self) {
        self.num.id = mk()
    }

    @move fn Whole(self, other: Self) {
        self.num = other.num
        self.num.renew()
    }

    fn op finally(self) {
        end(self.num.id)
    }
}

fn look_whole(p: Whole, k: i32) -> i32 {
    return p.num.id + k
}

class Given {
    pub var num: Num

    fn Given(self) {
        self.num.id = mk()
    }

    @move fn Given(self, other: Self) {
        self.num = other.num
        Num::renew(self.num)
    }

    fn op finally(self) {
        end(self.num.id)
    }
}

fn look_given(p: Given, k: i32) -> i32 {
    return p.num.id + k
}

class Lone {
    pub var ids: [i32; 1] = [0; 1]

    fn Lone(self) {
        self.ids[0] = mk()
    }

    @move fn Lone(self, other: Self) {
        self.ids    = other.ids
        self.ids[0] = mk()
    }

    fn op finally(self) {
        end(self.ids[0])
    }
}

fn look_lone(p: Lone, k: i32) -> i32 {
    return p.ids[0] + k
}

fn renew_handed(@inout h: Handed) {
    h.id = mk()
}

fn <T> look_generic(p: T, k: i32) -> i32 {
    return k
}

fn <T> call_generic(f: fn () -> T) -> i32 {
    return look_generic(f(), two())
}

fn new_made() -> Made {
    return Made()
}

fn main() -> i32 {
    look_made(Made(), two())
    row("made")
    take_made(Made(), two())
    row("made, taken")
    look_doubled(Doubled(), two())
    row("doubled")
    take_doubled(Doubled(), two())
    row("doubled, taken")
    look_branch(Branch(), two())
    row("branch")
    take_branch(Branch(), two())
    row("branch, taken")
    look_loop(Loop(), two())
    row("loop")
    take_loop(Loop(), two())
    row("loop, taken")
    look_lent(Lent(), two())
    row("lent")
    take_lent(Lent(), two())
    row("lent, taken")
    look_pointer(Pointer(), two())
    row("pointer")
    take_pointer(Pointer(), two())
    row("pointer, taken")
    look_method(Method(), two())
    row("method")
    take_method(Method(), two())
    row("method, taken")
    look_handed(Handed(), two())
    row("handed on")
    take_handed(Handed(), two())
    row("handed on, taken")
    look_late(Late(), two())
    row("late")
    take_late(Late(), two())
    row("late, taken")
    look_closure(Closure(), two())
    row("closure")
    take_closure(Closure(), two())
    row("closure, taken")
    look_moved(Moved(), two())
    row("another field takes")
    take_moved(Moved(), two())
    row("another field takes, taken")
    look_shared(Shared(), two())
    row("shared")
    take_shared(Shared(), two())
    row("shared, taken")
    look_many(Many(), two())
    row("each element")
    look_deep(Deep(), two())
    row("a part")
    look_whole(Whole(), two())
    row("a method of the part")
    look_given(Given(), two())
    row("a method given the part")
    look_lone(Lone(), two())
    row("one element")
    look_generic<Made>(Made(), two())
    row("generic function")
    call_generic<Made>(new_made)
    row("generic caller")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: made: ok
// CHECK: made, taken: ok
// CHECK: doubled: ok
// CHECK: doubled, taken: ok
// CHECK: branch: ok
// CHECK: branch, taken: ok
// CHECK: loop: ok
// CHECK: loop, taken: ok
// CHECK: lent: ok
// CHECK: lent, taken: ok
// CHECK: pointer: ok
// CHECK: pointer, taken: ok
// CHECK: method: ok
// CHECK: method, taken: ok
// CHECK: handed on: ok
// CHECK: handed on, taken: ok
// CHECK: late: ok
// CHECK: late, taken: ok
// CHECK: closure: ok
// CHECK: closure, taken: ok
// CHECK: another field takes: ok
// CHECK: another field takes, taken: ok
// CHECK: shared: ok
// CHECK: shared, taken: ok
// CHECK: each element: ok
// CHECK: a part: ok
// CHECK: a method of the part: ok
// CHECK: a method given the part: ok
// CHECK: one element: ok
// CHECK: generic function: ok
// CHECK: generic caller: ok
