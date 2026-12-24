// A generic parameter nothing deduces takes its default at a call, as at a
// construction: written arguments first, then the arguments' types, then a
// bound, then the default. Each function is called inferred and written out.

interface <U> To {
    fn get(self) -> U
}

struct Wide {
    var n: i64
}

extend Wide impl To<i64> {
    fn get(self) -> i64 {
        return self.n
    }
}

fn <T, U = i32> width(x: T) -> usize = sizeof(U)
fn <T, U = T> same(x: T) -> usize = sizeof(U)
fn <T = i64> alone() -> usize = sizeof(T)
fn <T, eval N: usize = 4> count(x: T) -> usize = N
fn <T, U = i16, ...R> head(x: T, ...rest: R) -> usize = sizeof(U)
fn <T impl To<U>, U = i8> bound_first(x: T) -> usize = sizeof(U)

// an overload that needs no default wins over one that takes it
fn choose(x: i64) -> i32 = 1
fn <T, U = i32> choose(x: T) -> i32 = 2

class Tool {
    fn Tool(self) { }
    fn <T, U = i64> method(self, x: T) -> usize = sizeof(U)
    static fn <T, U = i16> helper(x: T) -> usize {
        return sizeof(U)
    }
}

extend Tool {
    fn <T, U = T> added(self, x: T) -> usize = sizeof(U)
}

class <C> Holder {
    fn Holder(self) { }
    fn <U = C> outer(self) -> usize = sizeof(U)
}

// the body's own parameter is the argument
fn <T> through(x: T) -> usize = width(x) + width<T>(x) + same(x) + same<T>(x)
fn <T> counted(x: T) -> usize = count(x) + count<T>(x)

// a pointer parameter leaves the defaulted ones to be named by the call
fn <T, U = i32> pointed(x: *T) -> usize = sizeof(U)
fn <T, eval N: usize = 4> pointed_count(x: *T) -> usize = N
fn <T> through_pointer(x: *T) -> usize = pointed(x) + pointed<T, i64>(x) + pointed_count(
    x,
)

// a static method named through a generic type, with none, some and all of
// its arguments written
class <C> Maker {
    static fn <T, U = i32> made(x: *T) -> usize = sizeof(U)
}

fn <T> made_none(x: *T) -> usize = Maker<T>::made(x)
fn <T> made_some(x: *T) -> usize = Maker<T>::made<T>(x)
fn <T> made_all(x: *T) -> usize = Maker<T>::made<T, i64>(x)

fn main() -> i32 {
    var b: u8  = 1
    var l: i64 = 1
    var t      = Tool()
    var h      = Holder<i16>()

    if width(b) != 4 {
        return 1
    }

    if width<u8>(b) != 4 {
        return 2
    }

    if width<u8, i64>(b) != 8 {
        return 3
    }

    if same(b) != 1 {
        return 4
    }

    if same<i64>(l) != 8 {
        return 5
    }

    if alone() != 8 {
        return 6
    }

    if alone<u8>() != 1 {
        return 7
    }

    if count(b) != 4 {
        return 8
    }

    if count<u8, 2>(b) != 2 {
        return 9
    }

    if head(b, l, b) != 2 {
        return 10
    }

    if head<u8, i64>(b, l) != 8 {
        return 11
    }

    if bound_first(Wide { n: 1 }) != 8 {
        return 12
    }

    if bound_first<Wide, i64>(Wide { n: 1 }) != 8 {
        return 13
    }

    if choose(b) != 1 {
        return 14
    }

    if choose(l) != 1 {
        return 15
    }

    if choose<u8>(b) != 2 {
        return 16
    }

    if choose<u8, u8>(b) != 2 {
        return 17
    }

    if t.method(b) != 8 {
        return 18
    }

    if t.method<u8, u8>(b) != 1 {
        return 19
    }

    if Tool::helper(b) != 2 {
        return 20
    }

    if Tool::helper<u8, i64>(b) != 8 {
        return 21
    }

    if t.added(l) != 8 {
        return 22
    }

    if t.added<u8>(b) != 1 {
        return 23
    }

    if h.outer() != 2 {
        return 24
    }

    if h.outer<i64>() != 8 {
        return 25
    }

    if through(b) != 10 {
        return 26
    }

    if through<i64>(l) != 24 {
        return 27
    }

    if counted(b) != 8 {
        return 28
    }

    if pointed(&b) != 4 {
        return 29
    }

    if through_pointer(&b) != 16 {
        return 30
    }

    if through_pointer<i64>(&l) != 16 {
        return 31
    }

    if made_none(&b) != 4 {
        return 32
    }

    if made_some(&b) != 4 {
        return 33
    }

    if made_all(&b) != 8 {
        return 34
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: warning
// CHECK-NOT: error
