// kcc under clang-cl's command line: /Fo<dir>/ names the directory the
// objects go in, each one <stem>.obj as clang-cl names it, and the
// directory need not exist. /Fe<dir>/ names no file and stays refused.
// --freestanding keeps the test off an MSVC sysroot, which is not
// redistributable.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int add(int a, int b) { return a + b; }\n' > %t.d/a.c
// RUN: printf 'int sub(int a, int b) { return a - b; }\n' > %t.d/b.c
// RUN: printf 'int h() { return 2; }\n' > %t.d/x.cc

// Three inputs into a relative directory: one object each, none beside the
// sources.
// RUN: cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /nologo /c a.c b.c x.cc /Foout/ 2>&1 | %FileCheck %s --allow-empty
// RUN: od -An -tx1 -N2 %t.d/out/a.obj | %FileCheck %s --check-prefix=COFF
// RUN: od -An -tx1 -N2 %t.d/out/b.obj | %FileCheck %s --check-prefix=COFF
// RUN: od -An -tx1 -N2 %t.d/out/x.obj | %FileCheck %s --check-prefix=COFF
// RUN: ls %t.d | %FileCheck %s --check-prefix=CWD

// The dash spelling, and a directory that does not exist yet.
// RUN: cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /nologo -c a.c -Fo%t.d/deep/er/ 2>&1 | %FileCheck %s --allow-empty
// RUN: od -An -tx1 -N2 %t.d/deep/er/a.obj | %FileCheck %s --check-prefix=COFF

// CHECK-NOT: warning
// CHECK-NOT: error
// COFF: 64 86
// CWD-NOT: obj

// /Fe is the executable's file name: a directory there is still refused.
// RUN: { cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /c a.c /Feout/ 2>&1 || true; } | %FileCheck %s --check-prefix=FEDIR
// FEDIR: kcc: error: clang-cl option '/Fe' names a directory; kcc needs the output file's name
