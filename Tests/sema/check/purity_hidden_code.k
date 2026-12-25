// A written `const` or `@pure` covers code that no call in the body shows: a
// base's constructor, the first use of a `thread` variable, the default of a
// C++ parameter, the copy of an operator's operand and the assignment of a
// value that owns something. SC200E stands where the effect is certain. Where
// it is only possible the promise is accepted.

ffi "c++" import "inputs/purity_hidden.hh"

var made = 0
fn next() -> i32 {
    made += 1
    return made
}

class Item {
    pub var v: i32
    pub fn Item(self, v: i32) {
        self.v = v
    }

    @copy pub fn Item(self, const o: Self) {
        self.v = o.v
        made += 1
    }

    @pure pub fn op + (const self, o: Item) -> i32 {
        return self.v + o.v
    }
}

class Base {
    pub var y: i32
    pub fn Base(self) {
        made += 1
        self.y = 1
    }
}

class Derived derives Base {
    pub var z: i32 = 1
}

thread late: i32 = next()

@pure fn base_ctor(n: i32) -> i32 {
    var d = Derived()
    return d.z + n
}

@pure fn first_use(n: i32) -> i32 {
    return late + n
}

@pure fn cxx_first_use(n: i32) -> i32 {
    return counted + n
}

@pure fn cxx_default(n: i32) -> i32 {
    return called(n)
}

@pure fn operand(const a: Item, const b: Item) -> i32 {
    return a + b
}

@pure fn assigned(p: Item, const b: Item) -> i32 {
    p = b
    return p.v
}

@pure fn ok_first_use(n: i32) -> i32 {
    return constant + n
}

@pure fn ok_folded(n: i32) -> i32 {
    return folded(n)
}

@pure fn ok_reads(n: i32) -> i32 {
    return reads(n)
}

@pure fn ok_built(n: i32) -> i32 {
    var p: Pair
    return p.v + n
}

@pure fn <T> ok_number(const p: T) -> i32 {
    return 1
}

@pure fn <T> ok_generic(const p: T) -> i32 {
    return ok_number(p) + 1
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="'ok_"
// CHECK-DAG: purity_hidden_code.k:46:{{[0-9]+}}: error [SC200E]: 'base_ctor' is @pure, so it cannot call 'Base'
// CHECK-DAG: purity_hidden_code.k:51:{{[0-9]+}}: error [SC200E]: 'first_use' is @pure, so it cannot use the 'thread' variable 'late'
// CHECK-DAG: purity_hidden_code.k:55:{{[0-9]+}}: error [SC200E]: 'cxx_first_use' is @pure, so it cannot use the 'thread' variable 'counted'
// CHECK-DAG: purity_hidden_code.k:59:{{[0-9]+}}: error [SC200E]: 'cxx_default' is @pure, so it cannot use the default of parameter 'b'
// CHECK-DAG: purity_hidden_code.k:63:{{[0-9]+}}: error [SC200E]: 'operand' is @pure, so it cannot copy a '{{(const )?}}Item' into a parameter
// CHECK-DAG: purity_hidden_code.k:67:{{[0-9]+}}: error [SC200E]: 'assigned' is @pure, so it cannot assign a 'Item'
