// With no --os-dir the driver takes the os library from the toolchain layout
// beside the binary, <exe>/../lib/os, as it takes builtin and std. A layout
// without it is complete: no warning, and an import of `os` is one error
// that names the library and --os-dir.
//
// The binary is HARDLINKED into a fresh layout under %t: a symlink would not
// do, the driver resolves its own path and would find the real tree. Its
// shared libraries stay where they are (LD_LIBRARY_PATH), so the layout holds
// only what discovery looks at.

import os::probe

fn main() -> i32 {
    return probe::os_root_marker()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, default-sysroot
// RUN: rm -rf %t && mkdir -p %t/bin %t/lib/clang %t/src
// RUN: ln %kairo_bin %t/bin/kairo 2>/dev/null || cp %kairo_bin %t/bin/kairo
// RUN: ln -s %S/../../../Lib/builtin %t/lib/builtin
// RUN: ln -s %S/../../../Lib/std %t/lib/std
// RUN: ln -s %S/../../../build/llvm/lib/clang/* %t/lib/clang/
// RUN: ln -s "$(dirname %kairo_bin)/../sysroot" %t/sysroot
// RUN: cp %s %t/src/a.k
// RUN: cd %t/src
//
// No lib/os: the import does not resolve, and nothing warns.
// RUN: { env LD_LIBRARY_PATH="$(dirname %kairo_bin)/../lib" %t/bin/kairo --error-format=basic --type-check-only a.k 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=NOOS --implicit-check-not=warning
// NOOS: a.k:11:1: error [R001E]: the 'os' library is not available: no 'os' directory was found for it; pass --os-dir=<dir>
//
// lib/os in the layout: found with no flag.
// RUN: ln -s %S/inputs/os_root/lib/os %t/lib/os
// RUN: env LD_LIBRARY_PATH="$(dirname %kairo_bin)/../lib" %t/bin/kairo --error-format=basic --type-check-only a.k 2>&1 \
// RUN:   | %FileCheck %s --check-prefix=FOUND --allow-empty --implicit-check-not=warning --implicit-check-not=error
// FOUND-NOT: P008
