// A `var` field whose record type has a const field (so the record cannot be
// assigned, SC071E) is still initialized by the constructor's first whole
// write. Any later whole write of it is an assignment and is SC071E.

class Key {
    pub const a: i32
    fn Key(self, a: i32) { self.a = a }
}

class Holder {
    pub var other: Key
    fn Holder(self, c: bool) {
        if c { self.other = Key(3) } else { self.other = Key(4) }
    }
}

class Reset {
    pub var other: Key
    fn Reset(self) { self.other = Key(1) }
    fn again(self) { self.other = Key(5) }
}

class Twice {
    pub var other: Key
    fn Twice(self) {
        self.other = Key(1)
        self.other = Key(2)
    }
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: {{.*}}:20:22: error [SC071E]: cannot assign a 'Key': its field 'a' is const
// CHECK-NEXT: {{.*}}:5:1: note [I900N]: type declared here
// CHECK: {{.*}}:27:9: error [SC071E]: cannot assign a 'Key': its field 'a' is const
// CHECK-NEXT: {{.*}}:5:1: note [I900N]: type declared here
