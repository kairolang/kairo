// A member of an extension whose clause tests 'T derives Base' is called only where
// the type derives it: a call and a cast on another type are SC153E

interface Named { fn name(const self) -> i32 }

class Base { pub fn Base(self) { } }

class Kid derives Base {
    pub fn Kid(self) { }
    pub fn name(const self) -> i32 { return 1 }
}

class Grandkid derives Kid { pub fn Grandkid(self) { } }

class Other {
    pub fn Other(self) { }
    pub fn name(const self) -> i32 { return 2 }
}

class <T> Box { pub fn Box(self) { } }

extend <T> Box<T> requires T derives Base {
    pub fn alone(const self) -> i32 { return 3 }
    pub fn op as (const self) -> i32 { return 5 }
}

extend <T> Box<T> requires T impl Named && T derives Base {
    pub fn both(const self) -> i32 { return 6 }
}

fn right(const k: Box<Kid>, const g: Box<Grandkid>) -> i32 {
    return k.alone() + g.alone() + (k as i32) + k.both() + g.both()
}

fn wrong(const o: Box<Other>, const n: Box<i32>) -> i32 {
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'alone' cannot be called on 'Box<Other>'
    var s = o.alone()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'alone' cannot be called on 'Box<i32>'
    s += n.alone()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]:
    s += (o as i32)
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'both' cannot be called on 'Box<Other>'
    s += o.both()
    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
