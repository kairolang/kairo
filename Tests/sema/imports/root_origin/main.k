// RUN: cd %S && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s
//
// A stray std/module.k in the current directory pins `module std`, the
// installed library's name. R018E says how each root was found, so the
// scratch directory is not mistaken for a clash inside the installation.

// CHECK: error [R018E]: duplicate module root 'std'
// CHECK-SAME: both claim it (the first is the toolchain's library directory, the second is a subdirectory of the current directory)

fn main() {}
