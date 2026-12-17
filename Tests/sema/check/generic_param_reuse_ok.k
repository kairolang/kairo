// A method whose own type parameter has another name than the class's, a
// method of a class with no parameters of that name, and a nested generic
// type with its own name all keep working, written and inferred.

class <T> Box {
    pub var v: T

    pub fn Box(self, x: T) { self.v = x }

    pub fn <U> pair(const self, other: U) -> U { return other }
    pub fn get(const self) -> T { return self.v }
}

class Plain {
    pub fn <T> id(const self, x: T) -> T { return x }
}

class <A> Outer {
    pub var a: A

    class <B> Inner { pub var b: B }
}

extend <T> Box<T> {
    pub fn <V> twice(const self, x: V) -> V { return x }
}

fn <T> outer_fn(x: T) -> T {
    fn <U> inner(y: U) -> U { return y }
    return x
}

fn main() -> i32 {
    var b = Box<i32>(7)
    // written
    var w = b.pair<i32>(5)
    // inferred
    var i = b.pair(5)
    var p = Plain()
    var q = p.id(3)
    var e = b.twice(2)
    var f = outer_fn(1)
    if w + i + q + e + f + b.get() != 5 + 5 + 3 + 2 + 1 + 7 { return 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
