// LTO is built for ELF targets with an operating system and its C library.
// Elsewhere (MinGW, MSVC, Mach-O, WebAssembly, UEFI, a freestanding build)
// -O3 and -O4 compile native objects and link with no LTO; an explicit
// --lto there is a warning and changes nothing.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: %kairo %s --target=x86_64-windows-gnu -O3 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-windows-msvc -O3 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=arm64-apple-macosx14.0 -O4 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=wasm32-wasi -O3 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-unknown-uefi -O4 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-unknown-none-elf -O3 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-linux-musl --freestanding -O3 --print-clang-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-windows-gnu -O3 --lto=full --print-clang-args | %FileCheck %s --check-prefix=NONE
// NONE: -cc1
// NONE-NOT: -flto

// The link lines.
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding -O3 --print-ld-args | %FileCheck %s --check-prefix=NOLD
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-windows-gnu -O3 --print-ld-args | %FileCheck %s --check-prefix=NOLD %}
// NOLD-NOT: --lto-O

// An explicit --lto is a warning there.
// RUN: { %kairo %s --target=x86_64-unknown-none-elf --freestanding -O3 --lto=thin --print-ld-args 2>&1 || true; } | %FileCheck %s --check-prefix=WARN
// WARN: warning [U035W]: --lto=thin has no effect for x86_64-{{.*}}none-elf: link-time optimization is built only for ELF targets with an operating system and its C library
// RUN: %if sysroot-x86_64-windows-gnu %{ { %kairo %s --target=x86_64-windows-gnu -O3 --lto=full --print-ld-args 2>&1 || true; } | %FileCheck %s --check-prefix=WARNW %}
// WARNW: warning [U035W]: --lto=full has no effect for {{.*}}windows-gnu: link-time
