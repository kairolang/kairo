// The taken branch of `eval if T impl I` has I as a bound of T for every
// use in it: a call of a bounded function, an overload set told apart by
// `requires` clauses, a member with a clause, an operator and a
// conversion, as a declared bound gives them. Each instance runs its own
// branch. The else branch, what follows, and a test under `||` have the
// declared bounds only.

interface Loud {
    fn shout(const self) -> i32
}

struct Dog {
    var v: i32
}

extend Dog impl Loud {
    fn shout(const self) -> i32 {
        return self.v
    }
}

fn <T impl Loud> one(x: T) -> i32 {
    return x.shout() + 1
}

fn <T> say(x: T) -> i32 requires T impl Loud {
    return x.shout() * 10
}

fn <T> say(x: T) -> i32 requires !(T impl Loud) {
    return 0
}

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn get(self) -> i32 requires T impl Loud {
        return self.v.shout()
    }
}

fn <T> bounded(x: T) -> i32 {
    eval if T impl Loud {
        return one(x)
    } else {
        return 100
    }
}

fn <T> chosen(x: T) -> i32 {
    eval if T impl Loud {
        return say(x)
    }

    return 200
}

fn <T> member(b: *Box<T>) -> i32 {
    eval if T impl Loud {
        return b->get()
    }

    return 300
}

fn <T> both(x: T, y: T) -> bool {
    eval if (T impl Eq && T impl Ord) {
        return x == y
    }

    return false
}

fn <T> text(x: T) -> usize {
    eval if T impl ToString {
        var s = x as string
        return s.size()
    }

    return 0
}

eval if defined!(BAD) {
    fn <T> other_branch(x: T) -> i32 {
        eval if T impl Loud {
            return 1
        } else {
            return one(x)
        }
    }

    fn <T> after(x: T) -> i32 {
        eval if T impl Loud {
            var a = one(x)
        }

        return say(x)
    }

    fn <T> either(x: T) -> i32 {
        eval if T impl Loud || T impl Eq {
            return one(x)
        }

        return 0
    }
}

fn main() -> i32 {
    var d = Dog { v: 4 }
    var n = 7
    if bounded(d) != 5 || bounded(n) != 100 {
        return 1
    }

    if chosen(d) != 40 || chosen(n) != 200 {
        return 2
    }

    var bd = Box<Dog>(d)
    var bn = Box<i32>(n)
    if member(&bd) != 4 || member(&bn) != 300 {
        return 3
    }

    if !both(n, 7) || both(n, 8) {
        return 4
    }

    if text(d) != 3 {
        return 5
    }

    return 42
}

extend Dog impl ToString {
    fn op as(const self) -> string {
        return "dog"
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
// RUN: { %kairo %s -DBAD --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_branch_bound.k:91:20: error [R051E]: 'one' needs 'T' to implement 'Loud'
// CHECK: eval_if_branch_bound.k:87:9: note [R051N]: 'T' is declared with no bound
// CHECK: eval_if_branch_bound.k:100:16: error [SC320E]: call to 'say' cannot be resolved in this generic body
// CHECK: eval_if_branch_bound.k:105:20: error [R051E]: 'one' needs 'T' to implement 'Loud'
