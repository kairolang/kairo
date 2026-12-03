// kcc -### lists only the jobs the run starts, as clang's -### does: the
// Kairo backend's cc1 line (its main buffer is '<injected>') appears when the
// run compiles Kairo code (a .k input, or a .k a C++ input includes) and is
// absent from a C-only compile or link.

// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int f(void) { return 1; }\n' > %t.d/c.c
// RUN: printf 'int main(void) { return 0; }\n' > %t.d/m.c

// C-only compile: one cc1 line, the C input's.
// RUN: %kcc -### -c %t.d/c.c -o %t.d/c.o > %t.d/c_only.txt 2>&1
// RUN: not grep -F '<injected>' %t.d/c_only.txt
// RUN: grep -c '^clang -cc1' %t.d/c_only.txt | %FileCheck %s --check-prefix=ONE
// ONE: {{^}}1{{$}}

// C-only link: the C input's cc1 line and the link, no Kairo cc1.
// RUN: %kcc -### %t.d/m.c -o %t.d/m.exe > %t.d/c_link.txt 2>&1
// RUN: not grep -F '<injected>' %t.d/c_link.txt
// RUN: grep -c '^clang -cc1' %t.d/c_link.txt | %FileCheck %s --check-prefix=ONE

// A .k input: the Kairo cc1 line is listed.
// RUN: %kcc -### -c %s -o %t.d/k.o > %t.d/k.txt 2>&1
// RUN: %FileCheck %s --check-prefix=KAIRO < %t.d/k.txt
// KAIRO: {{^}}clang -cc1 {{.*}}<injected>

// A .k beside a C input in one link: both cc1 lines.
// RUN: %kcc -### %s %t.d/c.c -o %t.d/mixed.exe > %t.d/mixed.txt 2>&1
// RUN: %FileCheck %s --check-prefix=MIXED < %t.d/mixed.txt
// MIXED: {{^}}clang -cc1 {{.*}}<injected>
// MIXED: {{^}}clang -cc1 {{.*}}c.c{{$}}

// A C++ input that includes a .k compiles Kairo code too.
// RUN: cd %S/inputs/modpath && %kcc -### -I %S/inputs/modpath/sub -c use_y.cc > %t.d/inc.txt 2>&1
// RUN: %FileCheck %s --check-prefix=KAIRO < %t.d/inc.txt

fn main() -> i32 {
    return 0
}
