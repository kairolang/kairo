// A generic parameter that only another parameter's bound mentions is taken
// from the one instance of that bound the deduced type conforms to, by an
// `impl`, an `extend` or its members alone.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io

interface <U> To {
    fn get(self) -> U
}

interface <V> From {
    fn source(self) -> V
}

interface Marked {
    fn mark(const self) -> i64
}

struct S {
    var n: i64
}

extend S impl To<i64> {
    fn get(self) -> i64 {
        return self.n
    }
}

// no `impl`: the members alone conform
class Loose {
    pub fn get(self) -> i32 {
        return 11
    }
}

struct Seed {
    var n: i64
}

extend Seed impl From<u8> {
    fn source(self) -> u8 {
        return 9
    }
}

struct Outer {
    var n: i64
}

extend Outer impl To<Seed> {
    fn get(self) -> Seed {
        return Seed { n: self.n }
    }
}

struct Tagged {
    var n: i64
}

extend Tagged impl Marked {
    fn mark(const self) -> i64 {
        return self.n
    }
}

struct <T> Box {
    var v: T
}

// conditional: only a Box of a Marked type is a To<i64>
extend <T impl Marked> Box<T> impl To<i64> {
    fn get(self) -> i64 {
        return self.v.mark() * 2
    }
}

fn <T impl To<U>, U> take(x: T) -> U {
    return x.get()
}

fn <T impl To<U>, U impl From<V>, V> chain(x: T) -> V {
    return x.get().source()
}

// the bound deduces U, so the default is not used
fn <T impl To<U>, U = i32> over_default(x: T) -> usize {
    return sizeof U
}

// a call the arguments decide keeps its candidate
fn <T> pick(x: T) -> i32 {
    return 1
}

fn <T impl To<U>, U> pick(x: T) -> i32 {
    return 2
}

// a generic body whose call has only concrete arguments
fn <W> inside(w: W) -> i64 {
    return take(S { n: 3 })
}

class Host {
    pub fn <T impl To<U>, U> pull(self, x: T) -> U {
        return x.get()
    }
}

class <T impl To<U>, U> Holder {
    pub var held: T

    fn Holder(self, x: T) {
        self.held = x
    }

    pub fn out(self) -> U {
        return self.held.get()
    }
}

class <T impl To<U>, U = i32> Sized {
    pub var held: T

    fn Sized(self, x: T) {
        self.held = x
    }

    pub fn width(const self) -> usize {
        return sizeof U
    }
}

fn main() -> i32 {
    var s             = S { n: 7 }
    var inferred: i64 = take(s)
    var prefix        = take<S>(s)
    var written       = take<S, i64>(s)
    io::println(f"{inferred} {prefix} {written}")
    // CHECK: 7 7 7

    var loose = take(Loose())
    var box   = take(Box<Tagged> { v: Tagged { n: 21 } })
    io::println(f"{loose} {box}")
    // CHECK: 11 42

    var chained         = chain(Outer { n: 1 })
    var chained_written = chain<Outer, Seed, u8>(Outer { n: 1 })
    io::println(f"{chained} {chained_written}")
    // CHECK: 9 9

    io::println(f"{over_default(s)} {over_default<S, i64>(s)}")
    // CHECK: 8 8

    io::println(f"{pick(s)} {inside(true)}")
    // CHECK: 1 3

    var h              = Host()
    var method         = h.pull(s)
    var method_written = h.pull<S, i64>(s)
    io::println(f"{method} {method_written}")
    // CHECK: 7 7

    var holder         = Holder(s)
    var holder_written = Holder<S, i64>(s)
    var sized          = Sized(s)
    io::println(f"{holder.out()} {holder_written.out()} {sized.width()}")
    // CHECK: 7 7 8
    return 0
}
