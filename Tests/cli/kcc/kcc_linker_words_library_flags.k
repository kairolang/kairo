// The driver reads a library named by a linker's own flags as one given to `-l`:
// lld-link's /WHOLEARCHIVE: and /LIBPATH: in any case, and ld64.lld's
// -hidden-l. The library holds Kairo code, so the link takes the Kairo library.

fn main() { }

// TAKES: {{(lld-link|ld64.lld) .*<kairo-library>}}
// NONE-NOT: <kairo-library>

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, clang, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d/lib
// RUN: echo 'int main(void) { return 0; }' > %t.d/main.c
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %S/inputs/kairo_note.c -o %t.d/note.obj
// RUN: %llvm-ar rcs %t.d/lib/note.lib %t.d/note.obj
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc '-###' %t.d/main.c -Wl,/WHOLEARCHIVE:%t.d/lib/note.lib 2>&1 | %FileCheck %s --check-prefix=TAKES %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc '-###' %t.d/main.c -Wl,-wholearchive:%t.d/lib/note.lib 2>&1 | %FileCheck %s --check-prefix=TAKES %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc '-###' %t.d/main.c -Wl,/LIBPATH:%t.d/lib -lnote 2>&1 | %FileCheck %s --check-prefix=TAKES %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc '-###' %t.d/main.c -Wl,-LibPath:%t.d/lib -lnote 2>&1 | %FileCheck %s --check-prefix=TAKES %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc '-###' %t.d/main.c -Wl,/OPT:REF 2>&1 | %FileCheck %s --check-prefix=NONE %}
// RUN: %clang_c --target=x86_64-apple-macosx -c %S/inputs/kairo_note.c -o %t.d/note.o
// RUN: %llvm-ar rcs %t.d/lib/libnote.a %t.d/note.o
// RUN: %if sysroot-x86_64-macosx %{ %kcc --target=x86_64-apple-macosx '-###' %t.d/main.c -L %t.d/lib -Wl,-hidden-lnote 2>&1 | %FileCheck %s --check-prefix=TAKES %}
