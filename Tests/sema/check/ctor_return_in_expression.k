// A `return` inside an expression leaves the constructor as a statement one
// does. In an argument of a base initializer the base does not exist yet, and
// in the value of a field the object does not: SC174E at each `return`. One in
// a closure is the closure's own, and `-> !` never comes back to the object.

fn may(k: i32) panic(i32) -> i32 {
    if k == 0 {
        panic 5
    }

    return k
}

fn stop() -> ! {
    crash! "stop"
}

class Base {
    pub var k: i32
    fn Base(self, k: i32, j: i32) { self.k = k + j }
}

class <T> Holds {
    pub var x: T
    fn Holds(self, const x: T, k: i32) { self.x = x }
}

class CatchArm derives Base {
    fn CatchArm(self, k: i32) {
        Base::Base(self, 1, try may(k) catch => return)
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:49: error [SC174E]: a constructor cannot return before its base 'Base' is built
// BASE-NEXT: ctor_return_in_expression.k:[[@LINE-2]]:9: note [{{.*}}]: 'Base' is built here, once its arguments are evaluated; the object exists only after it
    }
}

class InBlock derives Base {
    fn InBlock(self, k: i32) {
        Base::Base(self, ({
            if k > 7 { return }
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:24: error [SC174E]: a constructor cannot return before its base 'Base' is built
            k
        }), 2)
    }
}

class Nested derives Base {
    fn Nested(self, k: i32) {
        Base::Base(self, ({
            var n = ({
                {
                    if k > 7 { return }
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:32: error [SC174E]: a constructor cannot return before its base 'Base' is built
                }
                k
            })
            n
        }), 2)
    }
}

class InIf derives Base {
    fn InIf(self, k: i32) {
        Base::Base(self, if k > 3 => 1 else => ({ if k > 2 { return } 5 }), 2)
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:62: error [SC174E]: a constructor cannot return before its base 'Base' is built
    }
}

class Twice derives Base {
    fn Twice(self, k: i32) {
        Base::Base(self, try may(k) catch => return, try may(k + 1) catch => return)
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:46: error [SC174E]
// BASE: ctor_return_in_expression.k:[[@LINE-2]]:78: error [SC174E]
    }
}

class <T> Generic derives Holds<T> {
    fn Generic(self, const x: T, k: i32) {
        Holds<T>::Holds(self, x, try may(k) catch => return)
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:54: error [SC174E]: a constructor cannot return before its base 'Holds' is built
    }
}

class FieldValue {
    const x: i32
    fn FieldValue(self, k: i32) {
        self.x = try may(k) catch => return
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:38: error [SC174E]: a constructor cannot return before its last const field is initialized
    }
}

class BeforeField {
    var on: bool
    fn BeforeField(self, k: i32) {
        var t = try may(k) catch => return
// BASE: ctor_return_in_expression.k:[[@LINE-1]]:37: error [SC174E]: a constructor cannot return before it has initialized its fields
        self.on = t > 1
    }
}

// The rest is legal.

class Closure derives Base {
    const x: i32
    fn Closure(self, k: i32) {
        Base::Base(self, (fn (v: i32) -> i32 { if v > 7 { return 7 } return v })(k), 2)
        self.x = (fn (v: i32) -> i32 { if v > 7 { return 7 } return v })(k)
    }
}

class Stops derives Base {
    fn Stops(self, k: i32) {
        Base::Base(self, try may(k) catch => stop(), if k > 3 => 1 else => stop())
    }
}

class After derives Base {
    const x: i32
    fn After(self, k: i32) {
        Base::Base(self, try may(k) catch => 4, 2)
        self.x = 1
        var t = try may(k) catch => return
        self.k = t
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BASE --implicit-check-not="error ["
