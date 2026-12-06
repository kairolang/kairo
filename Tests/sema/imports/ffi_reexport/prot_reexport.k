// `prot ffi import` re-exports the header's names to the files of its own
// module only. lib/inside.k is in lib's module and reaches
// `protkos::kos::f` and `protkos::top`; this file is outside every module
// and does not. lib/inside.k also calls `privkos::sibling`, which is `prot`
// by its module's default: the `priv` before privkos.k's ffi import is the
// import's own.
import lib::inside::inside
import lib::protkos

fn outside() -> i32 { return inside() + protkos::kos::f() }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: prot_reexport.k:10:50: error [R025E]: no member named 'kos' in module 'protkos'
