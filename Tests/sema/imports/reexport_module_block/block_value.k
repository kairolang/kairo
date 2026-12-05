import self::lib::foo
fn main() -> i32 { return foo::Util::helper() }

// --- lit wiring -----------------------------------------------------------
// lib/foo.k re-exports bar's helper; that is foo's surface, not Util's.
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: block_value.k:2:38: error [R025E]: no member named 'helper' in module 'Util'
