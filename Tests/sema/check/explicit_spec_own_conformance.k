// An explicit specialization declares its own conformance and members: `impl`
// on the specialization (or an `extend <> Box<u8> impl` of it) meets a bound,
// beside the generic extension's `impl` that covers the instances.

interface Show {
    fn show(self) -> i32
}

class <T> Box {
    pub var items: [T]
}

class <> Box<bool> impl Show {
    pub var bits: u8
    pub fn show(self) -> i32 = 1
}

class <> Box<u8> {
    pub var bits: u8
}

extend <> Box<u8> impl Show {
    pub fn show(self) -> i32 = 2
}

extend <T> Box<T> impl Show {
    pub fn show(self) -> i32 = 0
}

fn <S impl Show> need(s: S) -> i32 = s.show()

fn use() -> i32 {
    var a: Box<i32>
    var b: Box<bool>
    var c: Box<u8>
    return need(a) + need(b) + need(c) + b.show() + c.show()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --allow-empty
