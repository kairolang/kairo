// A shared library and a dynamic program for glibc bind every symbol when
// they are loaded: BIND_NOW (0x8) and FLAGS_1's NOW (0x1) stand in the
// dynamic section with no word from the user. `-z lazy` as raw linker words
// turns it off. A static link and one for musl, whose loader binds nothing
// lazily, get no word.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu, sysroot-x86_64-linux-musl, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=x86_64-linux-gnu --shared -o %t.d/def.so --cache-dir %t.d/c
// RUN: %objdump -p %t.d/def.so | %FileCheck %s --check-prefix=NOW
// RUN: %kairo %s --target=x86_64-linux-gnu -o %t.d/def.exe --cache-dir %t.d/c
// RUN: %objdump -p %t.d/def.exe | %FileCheck %s --check-prefix=NOW
// NOW-LABEL: Dynamic Section:
// NOW-DAG:   FLAGS 0x{{[0-9A-Fa-f]*[89A-Fa-f]$}}
// NOW-DAG:   FLAGS_1 0x{{[0-9A-Fa-f]*[13579BDFbdf]$}}

// RUN: %kairo %s --target=x86_64-linux-gnu --shared --ld-flags=-z --ld-flags=lazy -o %t.d/lazy.so --cache-dir %t.d/c
// RUN: %objdump -p %t.d/lazy.so | %FileCheck %s --check-prefix=LAZY
// RUN: %kairo %s --target=x86_64-linux-gnu --ld-flags=-z --ld-flags=lazy -o %t.d/lazy.exe --cache-dir %t.d/c
// RUN: %objdump -p %t.d/lazy.exe | %FileCheck %s --check-prefix=LAZY
// LAZY-LABEL: Dynamic Section:
// LAZY-NOT:   FLAGS 0x{{[0-9A-Fa-f]*[89A-Fa-f]$}}
// LAZY-NOT:   FLAGS_1 0x{{[0-9A-Fa-f]*[13579BDFbdf]$}}
// LAZY:       PLTGOT

// RUN: %kairo %s --target=x86_64-linux-gnu --static --print-ld-args | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args | %FileCheck %s --check-prefix=NONE
// NONE:     ld.lld
// NONE-NOT: -z now
// NONE:     -o{{ }}

// kcc's link is the same line.
// RUN: %if kcc %{ echo 'int main(void) { return 0; }' > %t.d/m.c %}
// RUN: %if kcc %{ %kcc --target=x86_64-linux-gnu %t.d/m.c -o %t.d/m '-###' 2>&1 | %FileCheck %s --check-prefix=KCC %}
// RUN: %if kcc %{ %kcc --target=x86_64-linux-gnu %t.d/m.c -Wl,-z,lazy -o %t.d/m '-###' 2>&1 | %FileCheck %s --check-prefixes=KCC,KLAZY %}
// KCC:        ld.lld
// KCC-SAME:   -z now
// KLAZY-SAME: -z lazy
