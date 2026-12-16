// A C++ host calls the statics of `extend Box<i32>` and `extend Box<i16>`
// (one name in both), of `extend <K> Box<K>` and of `extend <X> Box<*X>`
// (inputs/instance_extension_statics): each block's statics are in a
// companion struct of their own, named by the target's arguments, so the
// host names the instance it means and C++ overload resolution never picks
// between two instances' statics. Through kcc's `#include "boxext.k"`, and
// through the header --emit-headers writes.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: rm -f %t.exe
// RUN: %kcc %S/inputs/instance_extension_statics/box_main.cpp -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      107 204 5 9 204
// CHECK-EMPTY:
// RUN: %kairo -I %S/inputs/instance_extension_statics %S/inputs/instance_extension_statics/boxext.k --type-check-only --emit-headers %t.d/h
// RUN: %kcc -std=c++23 -fsyntax-only -I %t.d/h %S/inputs/instance_extension_statics/use.cc
