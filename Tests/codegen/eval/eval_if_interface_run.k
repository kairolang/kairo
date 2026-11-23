// The members an `eval if` in an interface or extension body keeps are
// compiled and called: a taken branch's requirement is reached through a
// generic bound (its witness), whether the condition folds before names
// are resolved or reads a type fact, through `derives`, from an else
// branch, when both branches declare it with different signatures, and
// when an extension supplies it; an extension's taken branch
// adds members to the type, a generic extension's included.

interface Named {
    fn id(self) -> i32
    eval if true {
        fn name(self) -> i32
    }
}

interface Wide {
    eval if sizeof(i64) == 8 {
        fn wide(self) -> i32
    } else {
        fn narrow(self) -> i32
    }
}

interface Picky {
    eval if false {
        fn gone(self) -> i32
    } else {
        fn kept(self) -> i32
    }
}

interface Width {
    eval if true {
        fn get(self) -> i64
    } else {
        fn get(self) -> i32
    }
}

interface Derived derives Named {
    fn own(self) -> i32
}

class Thing impl Named, Wide, Picky, Derived, Width {
    fn id(self) -> i32 { return 1 }
    fn name(self) -> i32 { return 2 }
    fn wide(self) -> i32 { return 4 }
    fn kept(self) -> i32 { return 8 }
    fn own(self) -> i32 { return 16 }
    fn get(self) -> i64 { return 256 }
}

class Box { var v: i32 = 32 }

extend Box {
    eval if false {
        fn get(self) -> i32 { return 0 }
    } else {
        fn get(self) -> i32 { return self.v }
    }
}

class Plain { var v: i32 = 64 }

extend Plain impl Named {
    fn id(self) -> i32 { return 0 }
    eval if true {
        fn name(self) -> i32 { return self.v }
    }
}

class <T> Cell { var v: T }

extend <T> Cell<T> {
    eval if sizeof(i32) == 4 {
        fn get(self) -> i32 { return 128 }
    }
}

fn <T impl Named> named(x: T) -> i32 { return x.name() }
fn <T impl Wide> wide(x: T) -> i32 { return x.wide() }
fn <T impl Picky> picky(x: T) -> i32 { return x.kept() }
fn <T impl Width> width(x: T) -> i64 { return x.get() }
fn <T impl Derived> derived(x: T) -> i32 { return x.name() + x.own() - 2 }

fn main() -> i32 {
    var t = Thing()
    var b = Box()
    var p = Plain()
    var c = Cell<i32>()
    var sum = named(t) + wide(t) + picky(t) + derived(t)
    sum += b.get() + named(p) + c.get() + (width(t) as i32)
    return sum - 510   // 2 + 4 + 8 + 16 + 32 + 64 + 128 + 256 = 510
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// CHECK-NOT: error
// RUN: %t.exe
