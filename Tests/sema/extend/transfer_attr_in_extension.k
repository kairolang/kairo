// '@copy' and '@move' mark the constructor that copies or moves. An extension
// adds no constructors, so on a method it declares they are misplaced, as on
// a method in a class body. A constructor written in an extension gets its
// own error and no second one for the attribute. '@move' on a parameter of an
// extension's method stays, and so do the constructors of the type's body

class A {
    pub var n: i32 = 0
    pub fn A(self) { }
    @copy pub fn A(self, const other: Self) { self.n = other.n }
}

extend A {
    @copy fn other(self) { }
    @move
    pub fn taken(self, o: i32) { self.n = o }
}

enum E { X, Y }

extend E {
    @move fn step(self) { }
}

extend i32 {
    @copy fn twice(self) -> i32 { return self * 2 }
}

class <T> G {
    pub var v: i32 = 0
}

extend <T> G<T> {
    @copy fn again(self) { }
}

type Alias = A

extend Alias {
    @copy fn A(self, const other: Self) { }
}

class Held {
    pub var n: i32 = 0
    pub fn Held(self) { }
    @move pub fn Held(self, other: Self) { self.n = other.n }
}

extend A {
    pub fn plain(self, @move h: Held) -> i32 { return self.n + h.n }
    static fn make() -> A { return A() }
}

// through an alias the constructor's name is the record's, not the alias's
extend Alias {
    @copy fn Alias(self, const o: Self) { self.n = 40 }
}

type Letter = E

extend Letter {
    @copy fn Letter(self, const o: Self) { }
}

// accepted: a class nested in an extension has constructors of its own
extend A {
    pub class Inner {
        pub var k: i32 = 0
        pub fn Inner(self) { }
        @copy pub fn Inner(self, const other: Self) { self.k = other.k }
    }
}

fn main() -> i32 {
    var a = A::make()
    var b = a
    return b.plain(Held())
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: transfer_attr_in_extension.k:14:5: error [SC143E]: '@copy' applies only to a copy or move constructor
// CHECK: transfer_attr_in_extension.k:15:5: error [SC143E]: '@move' applies only to a copy or move constructor
// CHECK: transfer_attr_in_extension.k:22:5: error [SC143E]: '@move' applies only to a copy or move constructor
// CHECK: transfer_attr_in_extension.k:26:5: error [SC143E]: '@copy' applies only to a copy or move constructor
// CHECK: transfer_attr_in_extension.k:34:5: error [SC143E]: '@copy' applies only to a copy or move constructor
// CHECK: transfer_attr_in_extension.k:40:{{[0-9]+}}: error [SC376E]: a constructor of 'A' cannot be declared in an extension
// CHECK: transfer_attr_in_extension.k:56:5: error [SC143E]: '@copy' applies only to a copy or move constructor
// CHECK: transfer_attr_in_extension.k:62:5: error [SC143E]: '@copy' applies only to a copy or move constructor
