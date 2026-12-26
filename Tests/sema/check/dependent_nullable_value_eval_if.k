// A branch of an 'eval if' an instance may never take is each instance's to
// judge: a nullable value written as its value type there is no error at the
// definition, whether the condition tests the parameter's type or a constant
// of it, and the instance that does not take the branch compiles and runs.

import std::io

class <T> Bag {
    pub var last: T
    fn Bag(self, v: T) {
        self.last = v
    }

    fn put(self, v: T) {
        self.last = v
    }
}

fn <T> by_type(xs: [T], d: T) -> T {
    eval if typeof T == f64 {
        return xs.pop()
    } else {
        return d
    }
}

fn <T> by_size(xs: [T], d: T) -> T {
    eval if sizeof T == 1 {
        return xs.pop()
    } else {
        return d
    }
}

fn <T> argument(xs: [T], d: T) -> T {
    var b = Bag<T>(d)
    eval if typeof T == f64 {
        b.put(xs.pop())
    }

    eval if sizeof T == 1 {
        b.put(xs.pop())
    }

    return b.last
}

fn <T> raw(xs: [*T], d: unsafe *T) -> unsafe *T {
    eval if typeof T == f64 {
        return xs.pop()
    } else {
        return d
    }
}

fn main() -> i32 {
    var        x: i32 = 4
    var unsafe *p     = raw([&x], unsafe &x)
    std::println(
        f"{by_type([1], 2)} {by_size([1], 3)} {argument([1], 5)} {p == unsafe &x}",
    )

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: 2 3 5 true
