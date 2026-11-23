// The default Linux build searches the host's system directories after the
// sysroot, so a header no root provides still resolves. When the roots named
// on the command line were meant to supply it -- an ffi import's header with
// --cxx-include / --ffi-include roots named and none holding it, or a named
// root that is missing or holds the header's first directory but not the
// header -- the host's copy stood in: P012W names the host directory and the
// roots searched. A header the host alone provides, with no clang-only root
// named, stays silent, and so does the include the host header itself makes
// (vlib/v.h includes vlib/w.h).
//
// NIX_CFLAGS_COMPILE's -isystem dirs join the host's system directories, so
// inputs/host_header/host plays the host's /usr/include here.
//
// A --target build never searches the host: the same import is file not found.

ffi "c++" import "vlib/v.h"

fn main() -> i32 {
    return vlib_v()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-glibc
// RUN: rm -rf %t && mkdir -p %t

// A named root holds vlib/ but not vlib/v.h.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --cxx-include %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=HOLD -DH=%S/inputs/host_header --implicit-check-not=P012W
// HOLD: host_header_named_root.k:16:18: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// HOLD-NEXT: note [I900N]: the include root '[[H]]/root' has 'vlib' but not 'vlib/v.h'
// HOLD-NEXT: note [P012N]: searched the include roots [[H]]/root and the sysroot before the host's system directories

// A named root that does not exist; -I and --ffi-include count as well.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --ffi-include %t/missing 2>&1 | %FileCheck %s --check-prefix=MISS -DT=%t --implicit-check-not=P012W
// MISS: host_header_named_root.k:16:18: warning [P012W]: 'vlib/v.h' was found only in the host's system directory
// MISS-NEXT: note [I900N]: the include root '[[T]]/missing' does not exist
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only -I %t/missing 2>&1 | %FileCheck %s --check-prefix=MISS -DT=%t --implicit-check-not=P012W

// A warning, not an error: the program builds and runs on the host's header,
// and a second build from the same cache warns again.
// RUN: rm -f %t.exe
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s -o %t.exe --cache-dir %t/cache --cxx-include %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s -o %t.exe --cache-dir %t/cache --cxx-include %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=WARN
// WARN: warning [P012W]: 'vlib/v.h' was found only in the host's system directory
// RUN: %t.exe; test $? -eq 7

// A --cxx-include root is named and none holds the imported header, though
// none claims vlib/ either.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --cxx-include %S/inputs/host_header/hdrs 2>&1 | %FileCheck %s --check-prefix=NONE -DH=%S/inputs/host_header --implicit-check-not=P012W
// NONE: host_header_named_root.k:16:18: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// NONE-NEXT: note [I900N]: no root named with --cxx-include or --ffi-include holds it
// NONE-NEXT: note [P012N]: searched the include roots [[H]]/hdrs and the sysroot

// Silent: a root holds the header; no root is named; only an -I root, which
// claims nothing, is named; --pkg-config added the only root, even a missing
// one.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --cxx-include %S/inputs/host_header/full --cxx-include %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only -I %S/inputs/host_header/hdrs 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: printf '#!/bin/sh\necho "-I%t/pkg_missing"\n' > %t/pkg-config && chmod +x %t/pkg-config
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' PKG_CONFIG=%t/pkg-config %kairo %s --type-check-only --pkg-config vlib 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: P012W
// QUIET-NOT: error

// --target is hermetic: no host directory, so no fallback to report.
// RUN: { env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --target=x86_64-linux-gnu --cxx-include %S/inputs/host_header/root 2>&1 || true; } | %FileCheck %s --check-prefix=HERM --implicit-check-not=P012W
// HERM: host_header_named_root.k:16:18: error [CL001E]: 'vlib/v.h' file not found
