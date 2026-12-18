// build.py links an out-of-place tree's sysroot (any --out, every worktree build) to one
// that carries every target the tests cross-compile for: the checkout's own release
// tree, in a git worktree the main checkout's, last the building compiler's (the seed's
// has x86_64 only). inputs/build_sysroot_link/check.py runs link_sysroot on fake trees;
// nothing is built.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/build_sysroot_link/check.py %S/../../.. %t.d | %FileCheck %s
// CHECK: main root: True None None
// CHECK-NEXT: worktree out: main, 2 targets, link
// CHECK-NEXT: worktree again: main, 2 targets, link
// CHECK-NEXT: main out: main, 2 targets, link
// CHECK-NEXT: own release: tree, 1 targets, link
// CHECK-NEXT: relative: True
// CHECK-NEXT: no release anywhere: seed, 1 targets, link
// CHECK-NEXT: existing: tree, 0 targets, dir
// CHECK-NEXT: worktree, main has no release: seed, 1 targets, link
