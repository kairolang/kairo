// The library layers stack builtin <- os <- sys <- std, each built on the
// ones below it, so a flag that takes one layer out needs the flags of every
// layer above it. Each of the 16 combinations of the four flags: the five
// that take out a layer together with everything above it build, and each
// of the other eleven is U031E naming the lowest layer's flag and the flags
// still missing above it, with no further error.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --type-check-only %s 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo --type-check-only --no-stdlib %s 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo --type-check-only --no-syslib --no-stdlib %s 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo --type-check-only --no-oslib --no-syslib --no-stdlib %s 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo --type-check-only --no-builtins --no-oslib --no-syslib --no-stdlib %s 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not=error --implicit-check-not=warning
// OK-NOT: {{.}}
// RUN: { %kairo --type-check-only --no-builtins %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E0 --implicit-check-not=error
// E0: error [U031E]: --no-builtins needs --no-oslib --no-syslib --no-stdlib
// E0-NEXT: note [U031N]: os, sys, std are built on builtin and cannot stay without it; add --no-oslib --no-syslib --no-stdlib
// E0: exit 1
// RUN: { %kairo --type-check-only --no-oslib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E1 --implicit-check-not=error
// E1: error [U031E]: --no-oslib needs --no-syslib --no-stdlib
// E1-NEXT: note [U031N]: sys, std are built on os and cannot stay without it; add --no-syslib --no-stdlib
// E1: exit 1
// RUN: { %kairo --type-check-only --no-builtins --no-oslib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E2 --implicit-check-not=error
// E2: error [U031E]: --no-builtins needs --no-syslib --no-stdlib
// E2-NEXT: note [U031N]: sys, std are built on builtin and cannot stay without it; add --no-syslib --no-stdlib
// E2: exit 1
// RUN: { %kairo --type-check-only --no-syslib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E3 --implicit-check-not=error
// E3: error [U031E]: --no-syslib needs --no-stdlib
// E3-NEXT: note [U031N]: std is built on sys and cannot stay without it; add --no-stdlib
// E3: exit 1
// RUN: { %kairo --type-check-only --no-builtins --no-syslib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E4 --implicit-check-not=error
// E4: error [U031E]: --no-builtins needs --no-oslib --no-stdlib
// E4-NEXT: note [U031N]: os, std are built on builtin and cannot stay without it; add --no-oslib --no-stdlib
// E4: exit 1
// RUN: { %kairo --type-check-only --no-oslib --no-syslib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E5 --implicit-check-not=error
// E5: error [U031E]: --no-oslib needs --no-stdlib
// E5-NEXT: note [U031N]: std is built on os and cannot stay without it; add --no-stdlib
// E5: exit 1
// RUN: { %kairo --type-check-only --no-builtins --no-oslib --no-syslib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E6 --implicit-check-not=error
// E6: error [U031E]: --no-builtins needs --no-stdlib
// E6-NEXT: note [U031N]: std is built on builtin and cannot stay without it; add --no-stdlib
// E6: exit 1
// RUN: { %kairo --type-check-only --no-builtins --no-stdlib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E7 --implicit-check-not=error
// E7: error [U031E]: --no-builtins needs --no-oslib --no-syslib
// E7-NEXT: note [U031N]: os, sys are built on builtin and cannot stay without it; add --no-oslib --no-syslib
// E7: exit 1
// RUN: { %kairo --type-check-only --no-oslib --no-stdlib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E8 --implicit-check-not=error
// E8: error [U031E]: --no-oslib needs --no-syslib
// E8-NEXT: note [U031N]: sys is built on os and cannot stay without it; add --no-syslib
// E8: exit 1
// RUN: { %kairo --type-check-only --no-builtins --no-oslib --no-stdlib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E9 --implicit-check-not=error
// E9: error [U031E]: --no-builtins needs --no-syslib
// E9-NEXT: note [U031N]: sys is built on builtin and cannot stay without it; add --no-syslib
// E9: exit 1
// RUN: { %kairo --type-check-only --no-builtins --no-syslib --no-stdlib %s 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=E10 --implicit-check-not=error
// E10: error [U031E]: --no-builtins needs --no-oslib
// E10-NEXT: note [U031N]: os is built on builtin and cannot stay without it; add --no-oslib
// E10: exit 1
