// A `pub import` re-exports macros the way it re-exports declarations
// (macros.mdx: macros follow the visibility rules of other declarations).
// m.k declares the macros; wild.k, named.k and braced.k re-export them with
// a wildcard, by name and in a braced list; chain.k re-exports wild.k.
// Each use_*.k reaches a macro through one of them: unqualified after a
// wildcard, by name (`import wild::twice!`) and qualified (`wild::twice!`).
//
// What does not cross: a private import (privlib.k), a macro a named
// re-export did not name (named.k re-exports twice! only), and a `priv`
// macro, which a wildcard re-export leaves behind. Through a re-export the
// errors say what they say at the defining file: a `priv` macro imported
// by name is not visible (R047E, not "cannot resolve"), and an import that
// left off the `!` gets the fix-it that adds it.
//
// On an import cycle the re-export is in place whatever the walk order:
// rx/module.k re-exports a.k and b.k, and b.k imports rx back and uses
// a.k's macro through module.k's re-export.
//
// inputs/macro_reexport holds the files; each use_ or neg_ file is one
// importer. inputs/macro_reexport_cycle holds the cycle.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/macro_reexport && %kairo use_wild.k -o %t.d/wild --cache-dir %t.d/c
// RUN: %t.d/wild; test $? -eq 42
// RUN: cd %S/inputs/macro_reexport && %kairo use_named.k -o %t.d/named --cache-dir %t.d/c
// RUN: %t.d/named; test $? -eq 42
// RUN: cd %S/inputs/macro_reexport && %kairo use_braced.k -o %t.d/braced --cache-dir %t.d/c
// RUN: %t.d/braced; test $? -eq 43
// RUN: cd %S/inputs/macro_reexport && %kairo use_chain.k -o %t.d/chain --cache-dir %t.d/c
// RUN: %t.d/chain; test $? -eq 44
// RUN: cd %S/inputs/macro_reexport && %kairo use_item.k -o %t.d/item --cache-dir %t.d/c
// RUN: %t.d/item; test $? -eq 45

// RUN: cd %S/inputs/macro_reexport && { %kairo neg_private.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PRIVIMPORT
// PRIVIMPORT: neg_private.k:2:27: error [R013E]: unknown macro 'twice!'

// RUN: cd %S/inputs/macro_reexport && { %kairo neg_named_only.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NAMEDONLY
// NAMEDONLY: neg_named_only.k:2:27: error [R013E]: unknown macro 'other!'

// RUN: cd %S/inputs/macro_reexport && { %kairo neg_priv_macro.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PRIVMACRO
// PRIVMACRO: neg_priv_macro.k:2:27: error [R013E]: unknown macro 'hidden!'

// RUN: cd %S/inputs/macro_reexport && { %kairo neg_hid_named.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=HIDNAMED
// HIDNAMED: neg_hid_named.k:1:1: error [R047E]: macro 'hidden!' is not visible here

// RUN: cd %S/inputs/macro_reexport && { %kairo neg_bare.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE: neg_bare.k:2:27: error [R013E]: unknown macro 'twice!': its import names 'twice' without the '!'
// BARE: fix-it:{{.*}}neg_bare.k":{1:19-1:19}:"!"

// RUN: cd %S/inputs/macro_reexport_cycle && %kairo main.k -o %t.d/cycle --cache-dir %t.d/c2
// RUN: %t.d/cycle; test $? -eq 46
