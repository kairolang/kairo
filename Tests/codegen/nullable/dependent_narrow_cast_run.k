// A nullable of an associated type that a `requires __builtin_is_same` equates
// with a concrete one casts as that type once it is proven non-null: `x as i64`
// reads the value, as it does for a concrete `i64?`. The same clause lets a
// plain `T` cast as the type it is equated with. Each is written with its type
// arguments and inferred.

interface Source {
    type Item
    fn next(self) -> Self::Item?
}

class Ticks {
    var left: i32

    pub fn Ticks(self, n: i32) {
        self.left = n
    }
}

extend Ticks impl Source {
    type Item = i64
    fn next(self) -> i64? {
        if self.left == 0 {
            return null
        }

        self.left -= 1
        return 5
    }
}

// The early return proves the place; the cast makes the value an `i64`.
fn <J impl Source> early(it: J) -> i64 requires __builtin_is_same<J::Item, i64>() {
    var x = it.next()
    if x == null {
        return -1
    }

    var y = x as i64
    return y + 1
}

// The test proves it in the branch.
fn <J impl Source> tested(it: J) -> i64 requires __builtin_is_same<J::Item, i64>() {
    var x = it.next()
    if x? {
        var y = x as i64
        return y + 2
    }

    return -1
}

// The target is the parameter the associated type is equated with.
fn <T, J impl Source> as_param(it: J) -> T? requires __builtin_is_same<J::Item, T>() {
    var x = it.next()
    if x == null {
        return null
    }

    var y = x as T
    return y
}

// A plain parameter equated with `i64` converts as an `i64` does.
fn <T> narrow(v: T) -> i32 requires __builtin_is_same<T, i64>() {
    return v as i32
}

fn main() -> i32 {
    if early(Ticks(1)) != 6 {
        return 1
    }

    if early(Ticks(0)) != -1 {
        return 2
    }

    if early<Ticks>(Ticks(1)) != 6 {
        return 3
    }

    if tested(Ticks(1)) != 7 {
        return 4
    }

    if tested<Ticks>(Ticks(0)) != -1 {
        return 5
    }

    var got? = as_param<i64, Ticks>(Ticks(1))
    if got == null || got != 5 {
        return 6
    }

    var none? = as_param<i64, Ticks>(Ticks(0))
    if none != null {
        return 7
    }

    if narrow(300 as i64) != 300 {
        return 8
    }

    if narrow<i64>(5000000000 as i64) != (5000000000 as i64 as i32) {
        return 9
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
