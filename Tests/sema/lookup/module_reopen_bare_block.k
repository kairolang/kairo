// A block with no modifier beside a `priv` or `prot` block of the same module:
// a use from another file reads one visibility for the whole module, so what
// one of the two blocks says would be ignored. Refused in both orders, and
// with no edit: no block is wrong by itself

priv module a { fn f() -> i32 { return 1 } }
module a { pub fn g() -> i32 { return 2 } }

module b { pub fn f() -> i32 { return 1 } }
priv module b { fn g() -> i32 { return 2 } }

prot module c { fn f() -> i32 { return 1 } }
module c { pub fn g() -> i32 { return 2 } }

module d { pub fn f() -> i32 { return 1 } }
prot module d { fn g() -> i32 { return 2 } }

// reported once, however many blocks write nothing
module e { pub fn f() -> i32 { return 1 } }
priv module e { fn g() -> i32 { return 2 } }
module e { pub fn h() -> i32 { return 3 } }

// a nested module, in two blocks of the outer one
pub module out { priv module inner { fn f() -> i32 { return 1 } } }
pub module out { module inner { pub fn g() -> i32 { return 2 } } }

// accepted: the same visibility on every block, or none, or none beside `pub`
priv module own { fn f() -> i32 { return 1 } }
priv module own { fn g() -> i32 { return 2 } }
module free { pub fn f() -> i32 { return 1 } }
module free { pub fn g() -> i32 { return 2 } }
module open { pub fn f() -> i32 { return 1 } }
pub module open { pub fn g() -> i32 { return 2 } }
module open { pub fn h() -> i32 { return 3 } }

fn main() -> i32 { return own::g() + free::g() + open::h() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:"
// CHECK:      module_reopen_bare_block.k:7:8: error [R001E]: module 'a' has a 'priv' block and one that writes no visibility; this is not supported yet, write 'priv' on every block or on none
// CHECK-NEXT: module_reopen_bare_block.k:6:13: note [R001N]: 'a' is 'priv' here
// CHECK:      module_reopen_bare_block.k:10:13: error [R001E]: module 'b' has a 'priv' block and one that writes no visibility
// CHECK-NEXT: module_reopen_bare_block.k:9:8: note [R001N]: 'b' writes no visibility here
// CHECK:      module_reopen_bare_block.k:13:8: error [R001E]: module 'c' has a 'prot' block and one that writes no visibility; this is not supported yet, write 'prot' on every block or on none
// CHECK-NEXT: module_reopen_bare_block.k:12:13: note [R001N]: 'c' is 'prot' here
// CHECK:      module_reopen_bare_block.k:16:13: error [R001E]: module 'd' has a 'prot' block and one that writes no visibility
// CHECK-NEXT: module_reopen_bare_block.k:15:8: note [R001N]: 'd' writes no visibility here
// CHECK:      module_reopen_bare_block.k:20:13: error [R001E]: module 'e' has a 'priv' block and one that writes no visibility
// CHECK-NEXT: module_reopen_bare_block.k:19:8: note [R001N]: 'e' writes no visibility here
// CHECK:      module_reopen_bare_block.k:25:25: error [R001E]: module 'inner' has a 'priv' block and one that writes no visibility
// CHECK-NEXT: module_reopen_bare_block.k:24:30: note [R001N]: 'inner' is 'priv' here
