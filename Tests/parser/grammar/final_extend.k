// `final` before `extend` is recorded on the block, generic or not, and
// prints in the tree; a plain extend carries none. The flag survives the
// serialized tree: the reloaded dump is the parsed one.
struct P { pub var x: i32 = 0 }
class <T> G { pub var v: T }
final extend P { pub fn one(const self) -> i32 { return 1 } }
extend Q { }
final extend <T> G<T> { pub fn two(const self) -> i32 { return 2 } }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=AST --implicit-check-not="error ["
// RUN: %kairo %s --syntax-only --print-ast=tree > %t.parsed
// RUN: %kairo %s --syntax-only --print-ast=tree --ast-roundtrip > %t.reloaded
// RUN: diff %t.parsed %t.reloaded
// RUN: %FileCheck %s --check-prefix=AST < %t.reloaded
// AST: ExtensionDecl final P
// AST: ExtensionDecl Q
// AST: ExtensionDecl final G<T>
