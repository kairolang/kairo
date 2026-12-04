// A C header replaced on disk while a program that imports it is compiled
// (codegen included): codegen reads the header again after the type check,
// and its warning about a deprecated function carries a note located in the
// header. clang's offsets into the bytes codegen read are never used
// against the bytes the type check read; each run succeeds or reports the
// change, and none is an internal compiler error.
//
// Many compiles run while another thread swaps the header between a long
// and a short version, both ending in the deprecated function.

// REQUIRES: long-tests
// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: python3 %S/inputs/header_rewrite_stress.py %t.d 12 build -- %kairo | %FileCheck %s
// CHECK: still: exit=0
// CHECK: deprecated
// CHECK: rewritten: runs=12 bad=0
