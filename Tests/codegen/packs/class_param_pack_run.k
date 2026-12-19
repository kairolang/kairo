// `...xs: T` with T a parameter of the CLASS (a plain pack, no type pack) is a
// run of arguments of one type: the receiver's record gives T, so a method, a
// static, a constructor and a member inherited from a generic base read the
// run as `[T;]` at the call, written or inferred.

class <T> Box {
    var seen: i32 = 0

    fn put(self, ...xs: T) -> usize {
        return xs.size()
    }

    fn last(self, d: T, ...xs: T) -> T {
        if xs.size() == 0 {
            return d
        }

        return xs[xs.size() - 1]
    }

    fn again(self, a: T, b: T) -> usize {
        return self.put(a, b)
    }

    static fn count(...xs: T) -> usize {
        return xs.size()
    }

    fn <U> lead(self, u: U, ...xs: T) -> usize {
        return xs.size()
    }
}

class Sub derives Box<i64> { }

class <T> Seed {
    var n: usize = 0

    fn Seed(self, ...xs: T) {
        self.n = xs.size()
    }
}

fn <T> through(b: Box<T>, x: T, y: T) -> usize {
    return b.put(x, y)
}

fn main() -> i32 {
    var b = Box<i32>{}
    if b.put(1, 2, 3) != 3 {
        return 1
    }

    if b.put() != 0 {
        return 2
    }

    if b.again(7, 8) != 2 || b.last(9) != 9 || b.last(1, 2, 3) != 3 {
        return 3
    }

    if Box<i32>::count(1, 2) != 2 {
        return 4
    }

    if b.lead(1.5, 4, 5) != 2 {
        return 5
    }

    var s = Sub{}
    if s.put(1, 2, 3, 4) != 4 {
        return 6
    }

    var c = Seed<u8>(1, 2, 3)
    if c.n != 3 {
        return 7
    }

    if through(b, 4, 5) != 2 {
        return 8
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
