// A kcc executable link with no entry named passes no -e, as clang does for
// -nostdlib: ld's own default (_start) is the entry, so a C file that defines
// _start links with no "cannot find entry symbol" warning. A -e, a
// -Wl,-e or an -Xkairo --entry names the entry, once. kairo's own --no-crt
// link is unchanged: with no crt to call main, `-e main` is injected.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'void _start(void) { for (;;) {} }\n' > %t.d/ns.c

// The plan: the link line of -nostdlib names no entry.
// RUN: %kcc --target=x86_64-linux-musl -nostdlib %t.d/ns.c -o %t.d/ns.out -### 2>&1 | grep '^ld.lld' > %t.d/none.plan
// RUN: not grep -e ' -e ' %t.d/none.plan
// RUN: %kcc --target=x86_64-linux-musl -nostartfiles %t.d/ns.c -o %t.d/ns.out -### 2>&1 | grep '^ld.lld' > %t.d/nostart.plan
// RUN: not grep -e ' -e ' %t.d/nostart.plan

// An entry the user names reaches the link once.
// RUN: %kcc --target=x86_64-linux-musl -nostdlib -e start2 %t.d/ns.c -o %t.d/ns.out -### 2>&1 | grep '^ld.lld' | grep -o ' -e [a-z0-9_]*' | %FileCheck %s --check-prefix=SEP
// SEP: -e start2
// SEP-NOT: -e
// RUN: %kcc --target=x86_64-linux-musl -nostdlib -Wl,-e,start2 %t.d/ns.c -o %t.d/ns.out -### 2>&1 | grep '^ld.lld' | grep -o ' -e [a-z0-9_]*' | %FileCheck %s --check-prefix=WL
// WL: -e start2
// WL-NOT: -e
// RUN: %kcc --target=x86_64-linux-musl -nostdlib -Xlinker -e -Xlinker start2 %t.d/ns.c -o %t.d/ns.out -### 2>&1 | grep '^ld.lld' | grep -o ' -e [a-z0-9_]*' | %FileCheck %s --check-prefix=XL
// XL: -e start2
// XL-NOT: -e
// RUN: %kcc --target=x86_64-linux-musl -nostdlib -Xkairo --entry=start2 %t.d/ns.c -o %t.d/ns.out -### 2>&1 | grep '^ld.lld' | grep -o ' -e [a-z0-9_]*' | %FileCheck %s --check-prefix=XK
// XK: -e start2
// XK-NOT: -e

// The link itself: no warning, and an executable.
// RUN: rm -f %t.d/ns.out
// RUN: %kcc --target=x86_64-linux-musl -nostdlib %t.d/ns.c -o %t.d/ns.out 2>&1 | %FileCheck %s --check-prefix=LINK --allow-empty
// LINK-NOT: L002W
// LINK-NOT: cannot find entry symbol
// RUN: test -f %t.d/ns.out

// kairo's own --no-crt link keeps its -e main.
// RUN: %kairo --target=x86_64-linux-musl --print-ld-args --no-crt %s | %FileCheck %s --check-prefix=KAIRO
// KAIRO: -e main
