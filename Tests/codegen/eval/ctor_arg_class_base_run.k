// A class with a base, a field default, an eval method, a `match` and
// overloaded constructors as a generic value argument: two calls that leave
// the same object name one type.
class Base {
    pub var id: i32
    eval fn Base(self, id: i32) {
        self.id = id
    }
}

class Capped derives Base {
    pub var n:    i32
    pub var kind: i32 = 3
    eval fn Capped(self, n: i32) {
        Base::Base(self, n * 0 + 8)
        self.n = n
        self.cap(5)
    }

    eval fn Capped(self, a: i32, b: i32) {
        Base::Base(self, 8)
        self.n = match a {
            case 1 => b
            case 2, 3 => b + 1
            default => 0
        }
    }

    eval fn cap(self, top: i32) {
        if self.n > top {
            self.n = top
        }
    }
}

class <eval C: Capped> At {
    fn At(self) { }
    fn sum(const self) -> i32 {
        return C.id * 10 + C.n + C.kind
    }
}

fn take(a: At<Capped(7)>) -> i32 {
    return a.sum()
}

fn main() -> i32 {
    var a: At<Capped(5)> = At<Capped(90)>()
    var r                = take(a)          // 80 + 5 + 3
    r += take(At<Capped(1, 5)>()) - 80 // 8
    r += take(At<Capped(3, 4)>()) - 80 // 8
    r += At<Capped(9, 9)>().sum() - 80 // 3
    return r                           // 107
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 107
