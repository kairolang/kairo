// A generic record built inside an eval fn, or a generic eval fn called from
// one, is evaluated where the eval fn's result is read, even when the
// generic's members are written after the body that uses them: through a
// path (`Outer<i32>::Gin<i64>(4)`), a non-generic class nested in a generic
// one (`Outer<i16>::Inner(5)`), a plain generic class (`Box<i64>(6)`), a
// generic eval fn written below its caller, and a non-generic class's eval
// method written above the generic class it builds. A generic class whose
// eval constructor has an eval local reading an eval fn written below it
// (`Tally<i8>(1)`) still sees that fn defined. Each value is distinct, so a
// wrong one changes the exit code.

class Holder {
    eval static fn mk() -> i64 {
        var b = Box<i64>(7)
        return b.v
    }
}

eval fn nested() -> i64 {
    var g = Outer<i32>::Gin<i64>(4)
    return g.v
}

eval fn inner() -> i64 {
    var i = Outer<i16>::Inner(5)
    return i.v
}

eval fn boxed() -> i64 {
    var b = Box<i64>(6)
    return b.v
}

eval fn picked() -> i64 {
    return pick<i64>(8)
}

class <T> Outer {
    pub class <U> Gin {
        pub var v: U
        pub eval fn Gin(self, v: U) {
            self.v = v
        }
    }

    pub class Inner {
        pub var v: i64
        pub eval fn Inner(self, v: i64) {
            self.v = v
        }
    }
}

class <U> Box {
    pub var v: U
    pub eval fn Box(self, v: U) {
        self.v = v
    }
}

class <U> Tally {
    pub var v: i64
    pub eval fn Tally(self, v: i64) {
        eval K = three()
        self.v = v + K
    }
}

eval fn three() -> i64 {
    return 3
}

eval fn <T> pick(v: T) -> T {
    return v
}

fn main() -> i32 {
    eval A = nested()
    eval B = inner()
    eval C = boxed()
    eval D = picked()
    eval E = Holder::mk()
    eval F = Tally<i8>(1)
    // The same construction in run-time code.
    var g = Outer<i32>::Gin<i64>(9)
    return ((A + B * 10 + C * 100 + D * 1000 + E * 10000 + g.v * 100000 + F.v * 7) % 256) as i32
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 250
