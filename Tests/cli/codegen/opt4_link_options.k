// -O4's link options. lld runs at -O3 (string tail merging, branch to
// branch; Mach-O compacts its bind opcodes). Relative relocations are packed
// as RELR where the loader reads them: the bundled musl and glibc 2.36 on,
// so not the glibc 2.31 sysroot. The output is stripped unless -g is given.
// With full LTO a class no native object or shared library can see counts
// as whole-program, except for a shared library, --export-dynamic,
// --emit-headers and -fno-rtti. -O3 adds none of these.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.h
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 --print-ld-args | %FileCheck %s --check-prefix=MUSL %}
// MUSL-DAG: {{(^| )}}-O3{{( |$)}}
// MUSL-DAG: -z pack-relative-relocs
// MUSL-DAG: --strip-all
// MUSL-DAG: --lto-whole-program-visibility
// MUSL-DAG: --lto-validate-all-vtables-have-type-infos

// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 -g --print-ld-args | %FileCheck %s --check-prefix=DEBUG %}
// DEBUG-NOT: --strip-all
// DEBUG:     {{(^| )}}-O3{{( |$)}}
// DEBUG-NOT: --strip-all

// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %s --target=x86_64-linux-gnu -O4 --print-ld-args | %FileCheck %s --check-prefix=GLIBC231 %}
// GLIBC231-NOT: pack-relative-relocs
// GLIBC231:     {{(^| )}}-O3{{( |$)}}
// GLIBC231-NOT: pack-relative-relocs

// Where a class can be derived from outside the link, or lld cannot check.
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %s --target=x86_64-linux-gnu -O4 --shared --print-ld-args | %FileCheck %s --check-prefix=NOWPV %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 --export-dynamic --print-ld-args | %FileCheck %s --check-prefix=NOWPV %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 -fno-rtti --print-ld-args | %FileCheck %s --check-prefix=NOWPV %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 --emit-headers %t.h --print-ld-args | %FileCheck %s --check-prefix=NOWPV %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O4 --lto=thin --print-ld-args | %FileCheck %s --check-prefix=NOWPV %}
// NOWPV-NOT: --lto-whole-program-visibility
// NOWPV:     {{(^| )}}-O3{{( |$)}}
// NOWPV-NOT: --lto-whole-program-visibility

// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx14.0 -O4 --print-ld-args | %FileCheck %s --check-prefix=MACHO %}
// MACHO: {{(^| )}}-O3{{( |$)}}

// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O3 --print-ld-args | %FileCheck %s --check-prefix=O3 %}
// O3-NOT: {{(^| )}}-O3{{( |$)}}
// O3-NOT: pack-relative-relocs
// O3-NOT: --strip-all
// O3-NOT: --lto-whole-program-visibility
