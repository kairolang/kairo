// At -O1 and up the link drops unreferenced sections with no flag, and the
// Kairo objects get a section per function and per variable so it has
// something to drop. -O0 and -Og keep every function for the debugger.
// -fno-gc-sections turns it off at -O2; an explicit -fno-function-sections
// wins over the split. Each target spells it its own way: ELF --gc-sections,
// Mach-O -dead_strip, COFF -opt:ref.

pub fn gc_probe_unused(x: i32) -> i32 {
    var s = 0
    for i in 0..x {
        s += i * 7
    }

    return s
}

pub fn gc_probe_used(x: i32) -> i32 {
    return x * 3 + 1
}

fn main() -> i32 {
    if gc_probe_used(4) == 13 {
        return 0
    }

    return 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d

// RUN: %kairo %s -O2 -o %t.d/o2 --cache-dir %t.d/c
// RUN: %t.d/o2
// RUN: %nm --defined-only %t.d/o2 | %FileCheck %s --check-prefix=GONE
// GONE-NOT: gc_probe_unused

// RUN: %kairo %s -O0 -o %t.d/o0 --cache-dir %t.d/c
// RUN: %t.d/o0
// RUN: %nm --defined-only %t.d/o0 | %FileCheck %s --check-prefix=KEPT
// KEPT: gc_probe_unused

// RUN: %kairo %s -Og -o %t.d/og --cache-dir %t.d/c
// RUN: %nm --defined-only %t.d/og | %FileCheck %s --check-prefix=KEPT

// RUN: %kairo %s -O2 -fno-gc-sections -o %t.d/off --cache-dir %t.d/c
// RUN: %t.d/off
// RUN: %nm --defined-only %t.d/off | %FileCheck %s --check-prefix=KEPT

// The Kairo TU's section split follows the link's gc.
// RUN: %kairo %s -O2 --print-clang-args | %FileCheck %s --check-prefix=SPLIT
// SPLIT: -ffunction-sections
// SPLIT: -fdata-sections
// RUN: %kairo %s -O0 --print-clang-args | %FileCheck %s --check-prefix=NOSPLIT
// RUN: %kairo %s -Og --print-clang-args | %FileCheck %s --check-prefix=NOSPLIT
// RUN: %kairo %s -O2 -fno-gc-sections --print-clang-args | %FileCheck %s --check-prefix=NOSPLIT
// NOSPLIT-NOT: -ffunction-sections
// NOSPLIT-NOT: -fdata-sections
// RUN: %kairo %s -O2 -fno-function-sections --print-clang-args | %FileCheck %s --check-prefix=DATAONLY
// DATAONLY-NOT: -ffunction-sections
// DATAONLY:     -fdata-sections
// DATAONLY-NOT: -ffunction-sections

// The link line, per target.
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O2 --print-ld-args | %FileCheck %s --check-prefix=ELF %}
// ELF: --gc-sections
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -Os --print-ld-args | %FileCheck %s --check-prefix=ELF %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O0 --print-ld-args | %FileCheck %s --check-prefix=ELFNONE %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -Og --print-ld-args | %FileCheck %s --check-prefix=ELFNONE %}
// ELFNONE-NOT: gc-sections
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O2 -fno-gc-sections --print-ld-args | %FileCheck %s --check-prefix=ELFOFF %}
// ELFOFF-NOT: {{(^| )}}--gc-sections
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx14.0 -O2 --print-ld-args | %FileCheck %s --check-prefix=MACHO %}
// MACHO: -dead_strip
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx14.0 -O0 --print-ld-args | %FileCheck %s --check-prefix=MACHONONE %}
// MACHONONE-NOT: -dead_strip
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --target=x86_64-pc-windows-msvc -O2 --print-ld-args | %FileCheck %s --check-prefix=COFF %}
// COFF: -opt:ref
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --target=x86_64-pc-windows-msvc -O0 --print-ld-args | %FileCheck %s --check-prefix=COFFNONE %}
// COFFNONE-NOT: -opt:ref
