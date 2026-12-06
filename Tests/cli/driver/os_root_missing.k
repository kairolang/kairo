// An import of a toolchain library the build has no directory for is one
// error that names the library and the flag that takes a directory, not a
// bare unresolved path. Libraries with their own missing-root warning (std,
// builtin) keep it.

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
// RUN: { env LD_LIBRARY_PATH="$(dirname %kairo_bin)/../lib" %t/bin/kairo --error-format=basic --type-check-only a.k 2>&1 || true; } \
// RUN:   | %FileCheck %s --implicit-check-not=warning
// CHECK: a.k:6:1: error [R001E]: the 'os' library is not available: no 'os' directory was found for it; pass --os-dir=<dir>
