// A field default moves a move-only field declared before it, so a default
// after it that reads the field reads it moved-from, as a method's second
// read of `self.m` does (moves.mdx, moving a field). A const field cannot be
// moved from.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class Own {
    pub var v: i32
    fn Own(self, v: i32) {
        self.v = v
    }

    @move fn Own(self, o: Self) {
        self.v = o.v
    }
}

fn take(o: Own) -> i32 {
    return o.v
}

class Twice {
    pub var m: Own = Own(1)
    pub var k: Own = m
    // CHECK: field_default_moves.k:[[@LINE+3]]:{{[0-9]+}}: error [SC052E]: 'm' is used after being moved
    // CHECK-NEXT: 'm' was moved here, into 'k'
    // CHECK-NEXT: assign a new value to 'm' before using it again
    pub var l: i32 = m.v
}

class Passed {
    pub var m: Own = Own(1)
    pub var n: i32 = take(m)
    // CHECK: field_default_moves.k:[[@LINE+1]]:{{[0-9]+}}: error [SC052E]: 'm' is used after being moved
    pub var k: Own = m
}

class Fixed {
    pub const m: Own = Own(1)
    // CHECK: field_default_moves.k:[[@LINE+2]]:{{[0-9]+}}: error [SC182E]: cannot copy a value of type 'Own'
    // CHECK-NEXT: 'm' is const, so the transfer into 'k' cannot move it
    pub var k: Own = m
}

// Another record's fields, and a field given away after its last read.
class Fine {
    pub var m: Own = Own(1)
    pub var l: i32 = m.v
    pub var k: Own = m
}

fn main() -> i32 {
    var a = Fine()
    return a.l
}
