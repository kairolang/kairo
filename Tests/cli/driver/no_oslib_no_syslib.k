// --no-oslib takes the os library out of the build and --no-syslib the sys
// library: neither is registered as a root, with or without its directory
// flag, so an import of it is an ordinary unresolved import (R011E), as
// std's is under --no-stdlib. Without the flags the same imports resolve:
// os in the tree --os-dir names, sys in the tree --sys-dir names.

import os::probe
import sys::probe as sys_probe

fn main() -> i32 {
    return probe::os_root_marker() + sys_probe::sys_root_marker()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t/sys
// RUN: printf 'module kairo::sys\n' > %t/sys/module.k
// RUN: printf 'pub fn sys_root_marker() -> i32 {\n    return 1\n}\n' > %t/sys/probe.k
//
// RUN: %kairo %s --type-check-only --os-dir=%S/inputs/os_root/lib/os --sys-dir=%t/sys 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --check-prefix=BOTH --implicit-check-not=error
// BOTH-NOT: {{.}}
//
// RUN: { %kairo %s --type-check-only --os-dir=%S/inputs/os_root/lib/os --sys-dir=%t/sys --no-syslib --no-stdlib 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=NOSYS --implicit-check-not=error
// NOSYS: no_oslib_no_syslib.k:8:1: error [R011E]: failed to resolve import path 'sys::probe'
//
// RUN: { %kairo %s --type-check-only --os-dir=%S/inputs/os_root/lib/os --sys-dir=%t/sys --no-oslib --no-syslib --no-stdlib 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=NOOS --implicit-check-not=error
// NOOS: no_oslib_no_syslib.k:7:1: error [R011E]: failed to resolve import path 'os::probe'
// NOOS: no_oslib_no_syslib.k:8:1: error [R011E]: failed to resolve import path 'sys::probe'
