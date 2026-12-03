// A defaulted `@move` copies a pointer field and leaves the address in the
// moved-from value; with a destructor that has a body, every move that does
// not end the source (a `@move` parameter, a generic local) releases it
// twice. So a defaulted `@move` is an error in a class whose destructor has
// a body and that holds an address by value, safe pointer or raw, directly
// or through a nullable, in a generic class too (classes-lifecycle.mdx,
// Defaulted moves of a class that releases an address). The notes point at
// the field and the destructor; a non-nullable `*T` gets one more, since it
// cannot be reset. No destructor, no address, an empty destructor body or a
// written body that resets the source are all accepted, and SC060W stops
// suggesting `= default` for a class the error would refuse.

class Node { pub var v: i32 = 0 }

class Owner {
    var node: *Node? = null
    @move fn Owner(self, other: Self) = default
    fn op finally(self) { if self.node? { @destroy self.node } }
}

class RawOwner {
    var buf: unsafe *i32 = &null
    @move fn RawOwner(self, other: Self) = default
    fn op finally(self) { self.buf = &null }
}

class Pinned {
    var at: *Node
    fn Pinned(self, n: *Node) { self.at = n }
    @move fn Pinned(self, other: Self) = default
    fn op finally(self) { @destroy self.at }
}

class <T> Holder {
    var p: *T? = null
    @move fn Holder(self, other: Self) = default
    fn op finally(self) { if self.p? { @destroy self.p } }
}

// Accepted from here on.
class NoDtor {
    var node: *Node? = null
    @move fn NoDtor(self, other: Self) = default
}

class NoAddress {
    var n: i32 = 0
    @move fn NoAddress(self, other: Self) = default
    fn op finally(self) { self.n = 0 }
}

class EmptyDtor {
    var node: *Node? = null
    @move fn EmptyDtor(self, other: Self) = default
    virtual fn op finally(self) { }
}

class Resets {
    var node: *Node? = null
    @move fn Resets(self, other: Self) {
        self.node  = other.node
        other.node = null
    }
    fn op finally(self) { if self.node? { @destroy self.node } }
}

class Implicit {
    var buf: unsafe *i32 = &null
    fn op finally(self) { self.buf = &null }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:17:{{[0-9]+}}: error [SC377E]: 'Owner' cannot have a defaulted '@move' constructor: it would leave the address in 'node' in the moved-from value, and the destructor runs on both
// DIAG-NEXT: {{.*}}:16:{{[0-9]+}}: note [I900N]: 'node' holds an address
// DIAG-NEXT: {{.*}}:18:{{[0-9]+}}: note [I900N]: the destructor is here
// DIAG-NEXT: {{.*}}:17:{{[0-9]+}}: note [I900N]: write the move: '@move fn Owner(self, other: Self) { ... }', taking each field and resetting the source's 'node'
// DIAG: {{.*}}:23:{{[0-9]+}}: error [SC377E]: 'RawOwner' cannot have a defaulted '@move' constructor: it would leave the address in 'buf' in the moved-from value, and the destructor runs on both
// DIAG-NEXT: {{.*}}:22:{{[0-9]+}}: note [I900N]: 'buf' holds an address
// DIAG-NEXT: {{.*}}:24:{{[0-9]+}}: note [I900N]: the destructor is here
// DIAG-NEXT: {{.*}}:23:{{[0-9]+}}: note [I900N]: write the move: '@move fn RawOwner(self, other: Self) { ... }', taking each field and resetting the source's 'buf'
// DIAG: {{.*}}:30:{{[0-9]+}}: error [SC377E]: 'Pinned' cannot have a defaulted '@move' constructor: it would leave the address in 'at' in the moved-from value, and the destructor runs on both
// DIAG-NEXT: {{.*}}:28:{{[0-9]+}}: note [I900N]: 'at' holds an address
// DIAG-NEXT: {{.*}}:31:{{[0-9]+}}: note [I900N]: the destructor is here
// DIAG-NEXT: {{.*}}:30:{{[0-9]+}}: note [I900N]: write the move: '@move fn Pinned(self, other: Self) { ... }', taking each field and resetting the source's 'at'
// DIAG-NEXT: {{.*}}:28:{{[0-9]+}}: note [I900N]: a '*Node' cannot be '&null': declare 'at' as '*Node?' so the move can reset it
// DIAG: {{.*}}:36:{{[0-9]+}}: error [SC377E]: 'Holder' cannot have a defaulted '@move' constructor: it would leave the address in 'p' in the moved-from value, and the destructor runs on both
// DIAG-NEXT: {{.*}}:35:{{[0-9]+}}: note [I900N]: 'p' holds an address
// DIAG-NEXT: {{.*}}:37:{{[0-9]+}}: note [I900N]: the destructor is here
// DIAG: {{.*}}:69:{{[0-9]+}}: warning [SC060W]: 'Implicit' has a custom destructor but no '@copy' or '@move' transfer constructor; it is implicitly copyable
// DIAG-NEXT: {{.*}}:69:{{[0-9]+}}: note [I900N]: declare it move-only: '@move fn Implicit(self, other: Self) { ... }' with a body that resets the source's 'buf'
