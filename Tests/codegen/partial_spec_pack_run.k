// Partial specializations whose pattern binds a type pack, compiled and
// run: the body an instance has is the one Kairo picked (the home's
// static_assert on __kairo_spec pins the backend to it). A trailing pack at
// the top level and nested in a record's arguments, an empty pack, and two
// partials ordered by their patterns.
class <T> Box {
    pub var v: i32 = 0

    pub fn Box(self) { }
}

struct <...T> Tup { }

class <R, ...Args> Traits {
    pub var tag: i32 = 1

    pub fn Traits(self) { }
    pub fn which(const self) -> i32 { return self.tag }
}

class <T, ...Args> Traits<Box<T>, Args...> {
    pub var tag: i32 = 2

    pub fn Traits(self) { }
    pub fn which(const self) -> i32 { return self.tag * 10 }
}

class <R> Nest {
    pub var tag: i32 = 3

    pub fn Nest(self) { }
    pub fn which(const self) -> i32 { return self.tag }
}

class <...T> Nest<Tup<T...>> {
    pub var tag: i32 = 4

    pub fn Nest(self) { }
    pub fn which(const self) -> i32 { return self.tag * 10 }
}

struct <A, ...Rest> Order {
    eval rank: i32 = 0
}

struct <A, ...Rest> Order<*A, Rest...> {
    eval rank: i32 = 1
}

struct <A, B, ...Rest> Order<*A, B, Rest...> {
    eval rank: i32 = 2
}

fn main() -> i32 {
    var a = Traits<i32, i8>()                 // the primary
    var b = Traits<Box<i32>>()                // the partial, an empty pack
    var c = Traits<Box<i32>, i8, i16>()       // the partial, two elements
    var d = Nest<i8>()
    var e = Nest<Tup<i8, i16>>()
    if a.which() != 1 || b.which() != 20 || c.which() != 20 {
        return 1
    }

    if d.which() != 3 || e.which() != 40 {
        return 2
    }

    if Order<i32, i8>::rank != 0 || Order<*i32>::rank != 1 || Order<*i32, i8, i16>::rank != 2 {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
