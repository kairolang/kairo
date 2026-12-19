// An explicit call of an operator on a bounded parameter, `s->op []=(k, v)`
// and `s.op +(x)`, names the bound's requirement and runs the argument's
// own operator through the interface's witness. The same call on a `derives`
// bound names the base's member. Each spelling reaches the operator the
// subscript or the binary operator reaches, through a pointer receiver, an
// `@inout` receiver, a generic class's field and an explicit argument list.

import std::io::println

interface Store {
    fn op [] (const self, i: usize) -> i32
    fn op []= (self, i: usize, v: i32)
}

interface Plus {
    fn op + (const self, o: i32) -> i32
}

class Box impl Store, Plus {
    pub var d:    [i32; 4] = [0, 0, 0, 0]
    pub var puts: i32      = 0
    fn op [] (const self, i: usize) -> i32 {
        return self.d[i]
    }

    fn op []= (self, i: usize, v: i32) {
        self.puts += 1
        self.d[i] = v
    }

    fn op + (const self, o: i32) -> i32 {
        return self.d[0] + o
    }
}

class Base {
    pub var d: [i32; 2] = [0, 0]
    fn op [] (const self, i: usize) -> i32 {
        return self.d[i]
    }

    fn op []= (self, i: usize, v: i32) {
        self.d[i] = v + 100
    }
}

class Kid derives Base { }

fn <S impl Store> put(s: *S, v: i32) {
    s->op []=(1, v)
}

fn <S impl Store> put_inout(@inout s: S, v: i32) {
    s.op []=(2, v)
}

fn <S impl Store> get(s: *const S) -> i32 {
    return s->op [](1)
}

fn <P impl Plus> add(p: *const P, o: i32) -> i32 {
    return p->op +(o)
}

fn <B derives Base> put_base(b: *B, v: i32) {
    b->op []=(0, v)
}

class <S impl Store> Holder {
    pub var s: S
    fn Holder(self) { }
    fn set(self, i: usize, v: i32) {
        self.s.op []=(i, v)
    }
}

fn main() -> i32 {
    var b = Box()
    put(&b, 7)
    put<Box>(&b, 8)
    put_inout(&b, 9)
    if get(const &b) != 8 {
        return 1
    }

    if b.d[2] != 9 || b.puts != 3 {
        return 2
    }

    if add(const &b, 5) != 5 {
        return 3
    }

    var k = Kid()
    put_base(&k, 3)
    if k.d[0] != 103 {
        return 4
    }

    var h = Holder<Box>()
    h.set(3, 6)
    if h.s.d[3] != 6 || h.s.puts != 1 {
        return 5
    }

    println(
        f"{get(const &b)} {b.d[2]} {b.puts} {add(const &b, 5)} {k.d[0]} {h.s.d[3]}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 8 9 3 5 103 6
