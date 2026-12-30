// Every block of a module that writes a visibility writes the same one: a use
// from another file reads the first block's, so another keyword on a later
// block would be ignored. A block with no modifier has no visibility of its
// own and stands beside a `pub` one

pub module a { pub fn f() -> i32 { return 1 } }
priv module a { fn g() -> i32 { return 2 } }

priv module b { fn f() -> i32 { return 1 } }
pub module b { pub fn g() -> i32 { return 2 } }

module c { pub fn f() -> i32 { return 1 } }
pub module c { pub fn g() -> i32 { return 2 } }
prot module c { fn h() -> i32 { return 3 } }

// the keyword of a group is its other members' too: reported with no edit
pub module d { pub fn f() -> i32 { return 1 } }
priv {
    module d { fn g() -> i32 { return 2 } }
}

// a nested module, in one block and across two of the outer one
pub module e {
    pub module inner { pub fn f() -> i32 { return 1 } }
    priv module inner { fn g() -> i32 { return 2 } }
}

pub module e {
    pub module inner { pub fn h() -> i32 { return 3 } }
}

// accepted: one visibility, or none written on some of the blocks
pub module ok { pub fn f() -> i32 { return 1 } }
pub module ok { pub fn g() -> i32 { return 2 } }
module ok { pub fn h() -> i32 { return 3 } }

module bare { pub fn f() -> i32 { return 1 } }
pub module bare { pub fn g() -> i32 { return 2 } }

priv module own { fn f() -> i32 { return 1 } }
priv module own { fn g() -> i32 { return 2 } }

pub module left { priv module same { fn f() -> i32 { return 1 } } }
pub module right { pub module same { pub fn f() -> i32 { return 1 } } }

// the first block is the first in the file, an `eval if` or not
eval if 1 == 1 {
    priv module branch { fn f() -> i32 { return 1 } }
}
pub module branch { pub fn g() -> i32 { return 2 } }

// a nested module with one block in each of two outer ones
pub module outer { pub module deep { pub fn f() -> i32 { return 1 } } }
pub module outer { priv module deep { fn g() -> i32 { return 2 } } }

// a macro's keyword stands at the call: reported with no edit
macro opened!(n) { pub module n { pub fn f() -> i32 { return 1 } } }
macro hidden!(n) { priv module n { fn g() -> i32 { return 2 } } }
opened!(made)
hidden!(made)

fn main() -> i32 { return ok::f() + ok::h() + bare::g() + own::g() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:"
// CHECK:      module_reopen_visibility.k:7:13: error [R001E]: module 'a' is reopened as 'priv', but its first block is 'pub'; every block of a module has one visibility
// CHECK-NEXT: fix-it:"{{.*}}module_reopen_visibility.k":{7:1-7:5}:"pub"
// CHECK-NEXT: module_reopen_visibility.k:6:12: note [R001N]: 'a' is 'pub' here
// CHECK:      module_reopen_visibility.k:10:12: error [R001E]: module 'b' is reopened as 'pub', but its first block is 'priv'
// CHECK-NEXT: fix-it:"{{.*}}module_reopen_visibility.k":{10:1-10:4}:"priv"
// CHECK-NEXT: module_reopen_visibility.k:9:13: note [R001N]: 'b' is 'priv' here
// CHECK:      module_reopen_visibility.k:14:13: error [R001E]: module 'c' is reopened as 'prot', but its first block is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}module_reopen_visibility.k":{14:1-14:5}:"pub"
// CHECK-NEXT: module_reopen_visibility.k:13:12: note [R001N]: 'c' is 'pub' here
// CHECK:      module_reopen_visibility.k:19:12: error [R001E]: module 'd' is reopened as 'priv', but its first block is 'pub'
// CHECK-NEXT: module_reopen_visibility.k:17:12: note [R001N]: 'd' is 'pub' here
// CHECK:      module_reopen_visibility.k:25:17: error [R001E]: module 'inner' is reopened as 'priv', but its first block is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}module_reopen_visibility.k":{25:5-25:9}:"pub"
// CHECK-NEXT: module_reopen_visibility.k:24:16: note [R001N]: 'inner' is 'pub' here
// CHECK:      module_reopen_visibility.k:50:12: error [R001E]: module 'branch' is reopened as 'pub', but its first block is 'priv'
// CHECK-NEXT: fix-it:"{{.*}}module_reopen_visibility.k":{50:1-50:4}:"priv"
// CHECK-NEXT: module_reopen_visibility.k:48:17: note [R001N]: 'branch' is 'priv' here
// CHECK:      module_reopen_visibility.k:54:32: error [R001E]: module 'deep' is reopened as 'priv', but its first block is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}module_reopen_visibility.k":{54:20-54:24}:"pub"
// CHECK-NEXT: module_reopen_visibility.k:53:31: note [R001N]: 'deep' is 'pub' here
// CHECK:      module_reopen_visibility.k:60:{{[0-9]+}}: error [R001E]: module 'made' is reopened as 'priv', but its first block is 'pub'
// CHECK-NEXT: module_reopen_visibility.k:59:{{[0-9]+}}: note [R001N]: 'made' is 'pub' here
