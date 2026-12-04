// A `pub import` re-exports macros the way it re-exports declarations
// (macros.mdx: macros follow the visibility rules of other declarations).
// m.k declares the macros; wild.k, named.k and braced.k re-export them with
// a wildcard, by name and in a braced list; chain.k re-exports wild.k.
// Each use_*.k reaches a macro through one of them: unqualified after a
// wildcard, by name (`import wild::twice!`) and qualified (`wild::twice!`).
//
// What does not cross: a private import (privlib.k), a macro a named
// re-export did not name (named.k re-exports twice! only), and a `priv`
// macro, which a wildcard re-export leaves behind.
//
// inputs/macro_reexport holds the files; each use_ or neg_ file is one importer.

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
