// A struct's members are `pub` when no visibility is written. `priv` or
// `prot` on one is obeyed but warned, once per member or group: a type that
// hides its members is a class. `pub` written out, a class, a union and a
// function added in an `extend` block are not warned.

struct Header {
    var length: u32
    pub var kind: u8
    priv var checksum: u32
    prot fn Header(self) { self.length = 0; self.kind = 0; self.checksum = 0 }
    priv {
        var spare: u8
    }
}

class Hidden {
    priv var secret: i32 = 0
}

union Bits {
    priv var word: u32
    var bytes: [u8; 4]
}

extend Header {
    priv fn sum(const self) -> u32 { return self.checksum }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 1>/dev/null || true; } | %FileCheck %s
// CHECK: struct_member_visibility_warned.k:9:5: warning [S114W]: 'priv' on a struct member: a struct's members are 'pub', and a type that hides its members is a class
// CHECK: struct_member_visibility_warned.k:10:5: warning [S114W]: 'prot' on a struct member
// CHECK: struct_member_visibility_warned.k:11:5: warning [S114W]: 'priv' on a struct member
// CHECK-NOT: {{error|warning}} [
