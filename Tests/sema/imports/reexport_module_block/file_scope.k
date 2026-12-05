import self::lib::foo
fn main() -> i32 {
    var t: foo::T = foo::mk()
    return foo::helper() + foo::Util::own() + t.x
}

// --- lit wiring -----------------------------------------------------------
// The file's own scope still answers with what it re-exports, for a value
// and a type; the block keeps its own declarations.
// RUN: cd %S && %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
