// A top-level macro with no visibility keyword has the default of any
// top-level declaration (macros.mdx: top-level macros follow the same
// visibility rules as other declarations; modules.mdx: unmarked is `priv`
// to its file, or `prot` to its module when the file is under a module.k).
//
// inputs/macro_default_vis: lib.k, in no module, declares the unmarked
// seven! (used by its own pub fn f) and the `pub` eight!. Another file
// reaches seven! by no import form: by name or braced it is not visible
// (R047E), after a wildcard or through a qualified path it is unknown
// (R013E). eight! and f are the control. mod/ is a module: its unmarked
// three! is `prot`, so mod/sib.k imports it and use_mod.k, outside the
// module, does not. The R047E says why, points at the definition and
// offers the `pub ` fix-it.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/macro_default_vis && %kairo lib.k --type-check-only
// RUN: cd %S/inputs/macro_default_vis && %kairo use_pub.k --type-check-only
// RUN: cd %S/inputs/macro_default_vis && %kairo mod/sib.k --type-check-only

// RUN: cd %S/inputs/macro_default_vis && { %kairo use_named.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NAMED
// NAMED: use_named.k:1:1: error [R047E]: macro 'seven!' is not visible here (it is private to its file: a declaration with no visibility keyword is 'priv' when its file has no module.k above it)
// NAMED-NEXT: fix-it:"{{.*}}lib.k":{1:1-1:1}:"pub "
// NAMED-NEXT: lib.k:1:7: note [R047N]: 'seven!' is declared here

// RUN: cd %S/inputs/macro_default_vis && { %kairo use_braced.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BRACED
// BRACED: use_braced.k:1:{{[0-9]+}}: error [R047E]: macro 'seven!' is not visible here

// RUN: cd %S/inputs/macro_default_vis && { %kairo use_wild.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=WILD --implicit-check-not="error ["
// WILD: use_wild.k:2:27: error [R013E]: unknown macro 'seven!'

// RUN: cd %S/inputs/macro_default_vis && { %kairo use_qual.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUAL --implicit-check-not="error ["
// QUAL: use_qual.k:2:27: error [R013E]: unknown macro 'seven!'

// RUN: cd %S/inputs/macro_default_vis && { %kairo use_mod.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MOD
// MOD: use_mod.k:1:1: error [R047E]: macro 'three!' is not visible here (it is protected to its module: a declaration with no visibility keyword is 'prot' in a module)
// MOD-NEXT: fix-it:"{{.*}}m.k":{1:1-1:1}:"pub "
// MOD-NEXT: {{.*}}m.k:1:7: note [R047N]: 'three!' is declared here
