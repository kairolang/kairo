// A closure that captures by pointer is accepted while it does not outlive
// what it captures (closures.mdx, Tether and Lifetime Safety): called in
// the captured local's scope, handed to a function that only calls it,
// stored to a variable of the local's own block or of a block inside it,
// or capturing `self`, which is the caller's. A copy capture may leave the
// scope, and so may a pointer capture of a global, which is named, not
// captured. The program runs and sums what the closures return.

var counter: i32 = 0

fn apply(f: fn() -> i32) -> i32 {
    return f()
}

class Counter {
    pub var n:    i32         = 0
    pub var bump: fn() -> i32 = fn () -> i32 { return 0 }
    fn arm(self) {
        self.bump = fn () -> i32 {
            self.n += 1
            return self.n
        }
    }
}

fn call_in_scope() -> i32 {
    var x = 1
    var f = fn ()|*x| -> i32 {
        *x += 1
        return *x
    }

    return f() + f()
}

fn passed_to_caller() -> i32 {
    var x = 10
    return apply(fn ()|const *x| -> i32 { return *x })
}

fn by_copy() -> fn() -> i32 {
    var x = 20
    return fn () -> i32 { return x }
}

fn by_named_copy() -> fn() -> i32 {
    var x = 21
    return fn ()|x| -> i32 { return x }
}

fn global_by_pointer() -> fn() -> i32 {
    return fn ()|*| -> i32 {
        counter += 1
        return counter
    }
}

fn same_block() -> i32 {
    var f = fn () -> i32 { return 0 }
    var x = 30
    f = fn ()|*x| -> i32 { return *x }
    return f()
}

fn inner_block() -> i32 {
    var s = 0
    {
        var x = 40
        var f = fn ()|*| -> i32 { return *x }
        s = f()
    }

    return s
}

fn main() -> i32 {
    var c = Counter()
    c.arm()
    c.bump()
    var total = call_in_scope()
    total += passed_to_caller()
    total += by_copy()()
    total += by_named_copy()()
    total += global_by_pointer()()
    total += same_block()
    total += inner_block()
    total += c.bump()
    return total - 129
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe; test $? -eq 0
