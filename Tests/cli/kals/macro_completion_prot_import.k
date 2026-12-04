// Completion offers the macros an import chain brings only where the
// compiler expands them (Tests/preprocessor/macro_prot.k). lib is a module:
// lib/x.k declares the `prot` macro mpx! and the `pub` macros mpm! and mpq!,
// lib/a.k carries them with a `prot import self::x::*`, lib/c.k carries a.k
// with a second `prot import`. Files of lib are offered all three through
// a.k (lib/via.k) and through c.k (lib/chained.k). hub.k, outside lib,
// writes `pub import lib::a::*`: a.k's `prot import` is checked against hub.k,
// so lib/launder.k, importing hub, is offered none, nor is outside.k
// importing a.k directly. A named macro import brings that one macro
// (named.k: mpm!, not mpq!). Both completion paths: the compiler's (index
// off) and the index's. Driven by inputs/macro_completion_prot_import.py
// over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/macro_completion_prot_import.py %lsp_dev %kals | %FileCheck %s
// CHECK: run lib/via.k macros: ['mpm!', 'mpq!', 'mpx!']
// CHECK-NEXT: run lib/chained.k macros: ['mpm!', 'mpq!', 'mpx!']
// CHECK-NEXT: run lib/launder.k macros: []
// CHECK-NEXT: run outside.k macros: []
// CHECK-NEXT: run named.k macros: ['mpm!']
// CHECK-NEXT: run clean shutdown: yes
// CHECK-NEXT: index settled: yes
// CHECK-NEXT: index lib/via.k macros: ['mpm!', 'mpq!', 'mpx!']
// CHECK-NEXT: index lib/chained.k macros: ['mpm!', 'mpq!', 'mpx!']
// CHECK-NEXT: index lib/launder.k macros: []
// CHECK-NEXT: index outside.k macros: []
// CHECK-NEXT: index named.k macros: ['mpm!']
// CHECK-NEXT: index clean shutdown: yes
