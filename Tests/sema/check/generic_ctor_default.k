// A transfer constructor has no generic parameters (SC110E), and `= default`
// is only for what the compiler has a body for: a constructor with no
// parameters, a transfer constructor and the destructor.

class Move {
    pub var v: i32 = 1
    @move fn <T> Move(self, other: Self) = default
}

class Copy {
    pub var v: i32 = 1
    @copy fn <T> Copy(self, const other: Self) { self.v = other.v }
}

class <U> Box {
    pub var v: U
    @move fn <T> Box(self, other: Self) = default
}

class Empty {
    pub var v: i32 = 1
    pub fn <T> Empty(self) = default
}

class Args {
    pub var v: i32 = 1
    pub fn <T> Args(self, x: T) = default
}

class Number {
    pub var v: i32 = 1
    pub fn Number(self, x: i32) = default
}

class Method {
    pub fn run(self) = default
}

class Fine {
    pub var v: i32 = 1
    pub fn Fine(self) = default
    pub fn <T> Fine(self, x: T) { self.v = 2 }
    @move fn Fine(self, other: Self) = default
    fn op finally (self) = default
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_ctor_default.k:7:11: error [SC110E]: a '@move' constructor cannot have generic parameters of its own; nothing is transferred through a generic one
// CHECK: generic_ctor_default.k:12:11: error [SC110E]: a '@copy' constructor cannot have generic parameters of its own; nothing is transferred through a generic one
// CHECK: generic_ctor_default.k:17:11: error [SC110E]: a '@move' constructor cannot have generic parameters of its own; nothing is transferred through a generic one
// CHECK: generic_ctor_default.k:22:9: error [SC001E]: 'Empty' cannot be '= default'; only a constructor with no parameters, a '@copy' or '@move' constructor and 'op finally' have a default, and none of them is generic
// CHECK: generic_ctor_default.k:27:9: error [SC001E]: 'Args' cannot be '= default'; only a constructor with no parameters, a '@copy' or '@move' constructor and 'op finally' have a default, and none of them is generic
// CHECK: generic_ctor_default.k:32:9: error [SC001E]: 'Number' cannot be '= default'; only a constructor with no parameters, a '@copy' or '@move' constructor and 'op finally' have a default, and none of them is generic
// CHECK: generic_ctor_default.k:36:9: error [SC001E]: 'run' cannot be '= default'; only a constructor with no parameters, a '@copy' or '@move' constructor and 'op finally' have a default, and none of them is generic
