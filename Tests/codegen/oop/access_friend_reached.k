// access_friend_reached.k -- exit 63
// A record befriends the functions of its file that reach what it hides, and no
// others: the backend declares each friend function again in every instance of a
// generic record. A function reaches a hidden member when it names one, and also
// when it builds a variable by a `priv` constructor, holds a value of a `priv`
// nested type it never names, goes through a `priv` base, calls a `priv`
// `op in` by a loop, or has a specialization or a local function that reaches one

class <T> Cell {
    priv var item: T
    pub fn Cell(self, t: T) { self.item = t }
}

class Once {
    pub var v: i32 = 3
    priv fn Once(self) { }
}

class Lock {
    pub fn Lock(self) { }
    pub fn key(const self) -> Self::Key { return Self::Key() }
    priv class Key {
        pub var k: i32 = 2
        pub fn Key(self) { }
    }
}

class Base {
    pub var b: i32 = 5
    pub fn Base(self) { }
}

class Narrow derives priv Base {
    pub fn Narrow(self) { }
}

class Steps {
    pub fn Steps(self) { }
    priv fn op in(const self) -> yield i32 {
        yield 4
        yield 5
    }
}

fn <T> by_name(c: *Cell<T>) -> T { return c->item }

fn by_default() -> i32 {
    var o: Once
    return o.v
}

fn by_value(l: *Lock) -> i32 {
    var k = l->key()
    return k.k
}

fn by_edge(n: *Narrow) -> i32 { return n->b }

fn by_loop(s: *Steps) -> i32 {
    var n = 0
    for i in *s { n += i }
    return n
}

fn <T> by_spec(c: *Cell<T>) -> i32 { return 1 }
fn <> by_spec<i32>(c: *Cell<i32>) -> i32 { return c->item }

fn by_local(c: *Cell<i32>) -> i32 {
    fn inner(d: *Cell<i32>) -> i32 { return d->item }
    return inner(c)
}

fn <T> plain(c: *Cell<T>, n: i32) -> i32 { return n + 1 }
fn plain_too(n: i32) -> i32 { return n + 1 }

fn main() -> i32 {
    var c = Cell<i32>(10)
    var l = Lock()
    var n = Narrow()
    var s = Steps()
    var r = by_name(&c) + by_default() + by_value(&l) + by_edge(&n) + by_loop(&s)
    return r + by_spec(&c) + by_local(&c) + plain(&c, 6) + plain_too(6)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: class Cell {
// CXX-DAG: friend {{.*}}by_name(
// CXX-DAG: friend {{.*}}by_default(
// CXX-DAG: friend {{.*}}by_value(
// CXX-DAG: friend {{.*}}by_edge(
// CXX-DAG: friend {{.*}}by_loop(
// CXX-DAG: friend {{.*}}by_spec(
// CXX-DAG: friend {{.*}}by_local(
// CXX: class Once {
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE-NOT: friend {{.*}}plain

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 63
