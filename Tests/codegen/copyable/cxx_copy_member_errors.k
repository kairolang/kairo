// A C++ record with a deleted copy constructor and a `copy` of another
// shape is not Copyable: it is not a COPY type, and its `copy` is C++'s own
// operation, so the note names the missing copy rather than that member.
ffi "c++" import "cxx_copy_member.h"

fn <T impl Copyable> dup(const x: T) -> T {
    return x.copy()
}

fn take(const p: PinnedCopy) {
    var q = dup(p)
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: cxx_copy_member_errors.k:11:13: error [SC162E]: 'PinnedCopy' does not conform to 'Copyable': no member 'copy' with the requirement's signature
// CHECK: note [I900N]: 'PinnedCopy' is not a COPY type, so it has no implicit 'copy': declare 'fn copy(const self) -> Self' on it
// CHECK-NOT: declares this 'copy'
