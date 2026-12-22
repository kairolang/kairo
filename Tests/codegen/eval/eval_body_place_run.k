// A compile-time body stays above everything that runs it. What it evaluates
// where it is defined can name a constant further down on a path it does not
// take, or in a part only an instance decides, and the constants above that
// one still run the body: through a bounded generic, as a field's default,
// through a virtual method, or named outright.

import std::io

eval fn pick(n: i32) -> i32 {
    if n == 0 {
        return 7
    }

    return n + LATE
}

eval(maybe) fn free() -> i32 {
    return pick(0)
}

eval fn local() -> i32 {
    eval X = pick(0)
    return X
}

interface Num {
    eval fn num(const self) -> i32
}

class Four impl Num {
    pub var v: i32

    eval fn Four(self, v: i32) {
        self.v = v
    }

    eval fn num(const self) -> i32 {
        return self.v + free()
    }
}

eval fn <T impl Num> next(x: T) -> i32 {
    return x.num() + 1
}

eval BOUNDED = next(Four(4))

class Default {
    pub var v: i32 = pick(0)

    eval fn Default(self) { }
}

eval MADE = Default()

class Base {
    pub var v: i32 = 3

    eval fn Base(self) { }

    pub virtual eval fn num(const self) -> i32 {
        return 1
    }

    pub eval fn plus_ten(const self) -> i32 {
        return self.num() + 10
    }
}

class Derived derives Base {
    eval fn Derived(self) { }

    pub override eval fn num(const self) -> i32 {
        return free()
    }
}

eval VIRTUAL = Derived().plus_ten()

// The instance decides these: the constant they compare with comes from an
// eval field and from a bounded generic.
class Table {
    pub eval ROWS: i32 = compute(3)
}

eval fn compute(x: i32) -> i32 {
    return x * 2
}

eval(maybe) fn <T> below_rows(x: T) -> bool {
    eval if (sizeof T) as i32 < LIMIT {
        return true
    }

    return false
}

eval(maybe) fn <T> below_bounded(x: T) -> bool {
    eval if (sizeof T) as i32 < BOUNDED {
        return true
    }

    return false
}

eval(maybe) fn <T> sum_rows(x: T) -> i32 {
    return compute(LIMIT + (sizeof T) as i32)
}

eval NAMED = free() + local()
eval LIMIT = Table::ROWS + 1
eval LATE  = LIMIT + 5

fn main() -> i32 {
    var one = 1
    io::println(f"above {NAMED} {BOUNDED} {MADE.v} {VIRTUAL} {free()} {LATE}")
    io::println(
        f"instance {below_rows(one)} {below_bounded(one)} {sum_rows(one)}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: above 14 12 7 17 7 12
// CHECK-NEXT: instance true true 22
