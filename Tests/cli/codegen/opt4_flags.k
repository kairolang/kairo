// -O4 is -O3 with full LTO and the linker's own optimizations. The compile
// is -O3's (cc1 has no level above it) with -flto=full; the link runs LTO at
// -O3 and adds lld's own -O3 to -O3's section GC and safe identical code
// folding. --lto still picks the LTO, and a run that does not link
// writes native objects, as at -O3.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --target=x86_64-linux-musl -O4 --print-clang-args | %FileCheck %s --check-prefix=CC1
// CC1:     -ffunction-sections
// CC1:     -fdata-sections
// CC1:     -flto=full
// CC1:     -flto-unit
// CC1:     -O3
// CC1-NOT: -O4

// RUN: %kairo %s --target=x86_64-linux-musl -O4 --lto=thin --print-clang-args | %FileCheck %s --check-prefix=THIN
// THIN: -flto=thin
// RUN: %kairo %s --target=x86_64-linux-musl -O4 -c --print-clang-args | %FileCheck %s --check-prefix=OBJ
// OBJ-NOT: -flto

// The link line.
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 --print-ld-args | %FileCheck %s --check-prefix=LD %}
// LD: --lto-O3
// LD: {{(^| )}}-O3{{( |$)}}
// LD: --gc-sections
// LD: --icf=safe
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 --lto=off -fno-gc-sections --print-ld-args | %FileCheck %s --check-prefix=LDOFF %}
// LDOFF-NOT: --lto-O
// LDOFF:     {{(^| )}}-O3{{( |$)}}
// LDOFF-NOT: {{(^| )}}--gc-sections

// --help names the level.
// RUN: %kairo --help | %FileCheck %s --check-prefix=HELP
// HELP: -O4
