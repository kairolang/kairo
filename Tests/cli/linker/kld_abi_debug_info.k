// The records of objects with debug information are found in all three formats,
// and in an archive whose one object with a record lies between two of C. Bytes
// in a debug section are no record. An object whose section table lays a debug
// section over the others, or past the end of the file, is read whole

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kld, clang, llvm-ar
// DEFINE: %{note} = %clang_c -g -c %S/../driver/inputs/abi_note.c -DBITS=1
// DEFINE: %{number} = %clang_c -g -c %S/../driver/inputs/abi_number.c
// DEFINE: %{kld} = $(dirname %kairo_bin)/kld -flavor gnu
// DEFINE: %{coff} = $(dirname %kairo_bin)/kld -flavor link /entry:main /subsystem:console /nodefaultlib
// DEFINE: %{macho} = $(dirname %kairo_bin)/kld -flavor darwin -arch arm64 -platform_version macos 11.0 11.0
// RUN: rm -rf %t.d && mkdir -p %t.d/coff %t.d/macho
// NOTE: kld: error: '@preserve_most' is used by {{[^ ]*}}one.o (LLVM 22) and {{[^ ]*(two[.]o|over[.]o|past[.]o|libmid[.]a[(]two[.]o[)])}} (LLVM 23)
// NUMBER: kld: error: {{[^ ]*}}n1.o was built for Kairo ABI 1, but {{[^ ]*(n2[.]o|libnum[.]a[(]n2[.]o[)])}} for Kairo ABI 2

// RUN: %{note} --target=x86_64-linux-musl -DMAJOR=22 -DFN=_start -o %t.d/one.o
// RUN: %{note} --target=x86_64-linux-musl -DMAJOR=23 -DFN=two_fn -o %t.d/two.o
// RUN: %{number} --target=x86_64-linux-musl -DNUMBER=1 -DFN=_start -o %t.d/n1.o
// RUN: %{number} --target=x86_64-linux-musl -DNUMBER=2 -DFN=two_fn -o %t.d/n2.o
// RUN: %{number} --target=x86_64-linux-musl -DFN=c_fn -o %t.d/c.o
// RUN: %{number} --target=x86_64-linux-musl -DFN=d_fn -o %t.d/d.o
// RUN: { %{kld} %t.d/one.o %t.d/two.o -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// RUN: { %{kld} %t.d/n1.o %t.d/n2.o -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NUMBER
// RUN: %llvm-ar rcs %t.d/libmid.a %t.d/c.o %t.d/two.o %t.d/d.o
// RUN: %llvm-ar rcs %t.d/libnum.a %t.d/c.o %t.d/n2.o %t.d/d.o
// RUN: { %{kld} %t.d/one.o %t.d/libmid.a -u two_fn -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// RUN: { %{kld} %t.d/n1.o %t.d/libnum.a -u two_fn -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NUMBER
// RUN: test ! -e %t.d/a.exe

// RUN: %{note} --target=x86_64-pc-windows-msvc -DMAJOR=22 -DFN=main -o %t.d/coff/one.o
// RUN: %{note} --target=x86_64-pc-windows-msvc -DMAJOR=23 -DFN=two_fn -o %t.d/coff/two.o
// RUN: %{number} --target=x86_64-pc-windows-msvc -DNUMBER=1 -DFN=main -o %t.d/coff/n1.o
// RUN: %{number} --target=x86_64-pc-windows-msvc -DNUMBER=2 -DFN=two_fn -o %t.d/coff/n2.o
// RUN: { %{coff} %t.d/coff/one.o %t.d/coff/two.o /out:%t.d/coff/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// RUN: { %{coff} %t.d/coff/n1.o %t.d/coff/n2.o /out:%t.d/coff/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NUMBER
// RUN: test ! -e %t.d/coff/a.exe

// RUN: %{note} --target=arm64-apple-macosx11.0 -DMAJOR=22 -DFN=main -o %t.d/macho/one.o
// RUN: %{note} --target=arm64-apple-macosx11.0 -DMAJOR=23 -DFN=two_fn -o %t.d/macho/two.o
// RUN: %{number} --target=arm64-apple-macosx11.0 -DNUMBER=1 -DFN=main -o %t.d/macho/n1.o
// RUN: %{number} --target=arm64-apple-macosx11.0 -DNUMBER=2 -DFN=two_fn -o %t.d/macho/n2.o
// RUN: { %{macho} %t.d/macho/one.o %t.d/macho/two.o -o %t.d/macho/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// RUN: { %{macho} %t.d/macho/n1.o %t.d/macho/n2.o -o %t.d/macho/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NUMBER
// RUN: test ! -e %t.d/macho/a.exe

// RUN: echo '__attribute__((section(".debug_note"))) const unsigned char n[8] = {0x7f, 75, 65, 66, 73, 1, 1, 23};' > %t.d/in.c
// RUN: %clang_c --target=x86_64-linux-musl -c %t.d/in.c -o %t.d/in.o
// RUN: %{kld} %t.d/one.o %t.d/in.o -o %t.d/in.exe

// RUN: python3 %S/inputs/debug_section_at.py %t.d/two.o over %t.d/over.o
// RUN: { %{kld} %t.d/one.o %t.d/over.o -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// RUN: python3 %S/inputs/debug_section_at.py %t.d/two.o past %t.d/past.o
// RUN: { %{kld} %t.d/one.o %t.d/past.o -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// RUN: test ! -e %t.d/a.exe
