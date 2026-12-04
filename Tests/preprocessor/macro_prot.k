// A `prot` macro is visible in every file of its module, and a `prot
// import` re-exports macros to the files of the importing file's module
// (macros.mdx: top-level macros follow the visibility rules of other
// declarations; modules.mdx Visibility Scopes; imports.mdx Visibility on
// Imports).
//
// inputs/macro_prot/lib is a module (lib/module.k). lib/x.k declares the
// `prot` macro px! and the `pub` macro pm!; lib/a.k carries both with a
// `prot import self::x::*`. Inside lib, px! is reached by wildcard, by name
// and qualified (sib_*.k), both macros through a.k (via_prot.k), and through
// a second `prot import` hop, lib/c.k of lib/a.k (chained.k).
//
// A chain does not launder a `prot import`: hub.k, outside lib, writes `pub
// import lib::a::*`, and lib/launder.k imports hub. a.k's `prot import` is
// checked against hub.k, the file whose import reached a.k, so pm! does not
// get through, as for declarations
// (Tests/sema/imports/prot_reexport/outside_chain.k). The nearest module.k
// decides: lib/sub is a module of its own, so its `prot` macro sp! is not
// visible in lib/nested.k.
//
// Outside lib the same imports reach neither: px! is unknown after a
// wildcard or a qualified path and not visible by name (R047E), and a.k's
// `prot import` carries nothing to an outside importer, pub macro or not
// (R013E, and R011E for a named import). A file in no module (loose/) has
// a `prot` that reaches only itself. pm! through lib/x.k directly is the
// control.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/macro_prot && %kairo lib/sib_wild.k --type-check-only
// RUN: cd %S/inputs/macro_prot && %kairo lib/sib_named.k --type-check-only
// RUN: cd %S/inputs/macro_prot && %kairo lib/sib_qual.k --type-check-only
// RUN: cd %S/inputs/macro_prot && %kairo lib/via_prot.k --type-check-only
// RUN: cd %S/inputs/macro_prot && %kairo lib/chained.k --type-check-only
// RUN: cd %S/inputs/macro_prot && %kairo use_pub.k --type-check-only

// RUN: cd %S/inputs/macro_prot && { %kairo use_wild.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=WILD --implicit-check-not="error ["
// WILD: use_wild.k:2:27: error [R013E]: unknown macro 'px!'

// RUN: cd %S/inputs/macro_prot && { %kairo use_named.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NAMED --implicit-check-not="error ["
// NAMED: use_named.k:1:1: error [R047E]: macro 'px!' is not visible here

// RUN: cd %S/inputs/macro_prot && { %kairo use_qual.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUAL --implicit-check-not="error ["
// QUAL: use_qual.k:2:27: error [R013E]: unknown macro 'px!'

// RUN: cd %S/inputs/macro_prot && { %kairo use_via_prot.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=VIA --implicit-check-not="error ["
// VIA: use_via_prot.k:2:27: error [R013E]: unknown macro 'pm!'

// RUN: cd %S/inputs/macro_prot && { %kairo use_via_named.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=VIANAMED --implicit-check-not="error ["
// VIANAMED: use_via_named.k:1:1: error [R011E]: cannot resolve imported macro 'pm!'

// RUN: cd %S/inputs/macro_prot && { %kairo loose/use.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LOOSE --implicit-check-not="error ["
// LOOSE: use.k:2:27: error [R013E]: unknown macro 'lp!'

// RUN: cd %S/inputs/macro_prot && { %kairo lib/launder.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LAUNDER --implicit-check-not="error ["
// LAUNDER: launder.k:2:34: error [R013E]: unknown macro 'pm!'

// RUN: cd %S/inputs/macro_prot && { %kairo lib/nested.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NESTED --implicit-check-not="error ["
// NESTED: nested.k:2:33: error [R013E]: unknown macro 'sp!'
