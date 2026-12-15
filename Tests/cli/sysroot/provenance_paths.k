// A share's provenance.toml records repo-relative paths, and packaging refuses packaged text
// that holds an absolute path of the build machine.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: python3 %S/inputs/provenance_paths.py %S/../../../Scripts 2>&1 | %FileCheck %s
// CHECK: refused
