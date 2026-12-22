// The library reference generator over a small library: the pages it writes are the ones in
// inputs/want, and a declaration inside an `eval if` is on its page like any other.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/Lib --docs %t.d/docs --allow-undocumented
// RUN: diff -r --strip-trailing-cr %S/inputs/want/library %t.d/docs/library
