// A named import of a macro whose written `priv` or `prot` keeps it out of
// reach (R047E): the error says why, a note points at the definition, and
// the fix-it replaces the written keyword with `pub` (an unmarked macro gets
// `pub ` inserted instead: macro_default_visibility.k).
//
// inputs/macro_written_vis: lib.k, in no module, declares `priv macro
// hidden!` and `prot macro px!` and uses both in its own pub fn f. use_ok.k
// imports f and is the control.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/macro_written_vis && %kairo lib.k --type-check-only
// RUN: cd %S/inputs/macro_written_vis && %kairo use_ok.k --type-check-only

// RUN: cd %S/inputs/macro_written_vis && { %kairo use_priv.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PRIV
// PRIV: use_priv.k:1:1: error [R047E]: macro 'hidden!' is not visible here (it is declared private in its module)
// PRIV-NEXT: fix-it:"{{.*}}lib.k":{1:1-1:5}:"pub"
// PRIV-NEXT: lib.k:1:12: note [R047N]: 'hidden!' is declared here

// RUN: cd %S/inputs/macro_written_vis && { %kairo use_prot.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PROT
// PROT: use_prot.k:1:1: error [R047E]: macro 'px!' is not visible here (it is declared protected, and its file is in no module: visible only in its file)
// PROT-NEXT: fix-it:"{{.*}}lib.k":{2:1-2:5}:"pub"
// PROT-NEXT: lib.k:2:12: note [R047N]: 'px!' is declared here
