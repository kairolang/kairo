// kld by hand compares the Kairo objects of its command line, a response file's
// among them, as the compiler does for its own links: refused before the link,
// or after it for an archive's member that the link takes. One it leaves out,
// and a link with no Kairo object, are lld's alone.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kld, clang, llvm-ar
// DEFINE: %{cc} = %clang_c --target=x86_64-linux-musl -c %S/../driver/inputs/abi_number.c
// DEFINE: %{kld} = $(dirname %kairo_bin)/kld -flavor gnu
// DEFINE: %{coff} = $(dirname %kairo_bin)/kld -flavor link /entry:main /subsystem:console /nodefaultlib
// DEFINE: %{macho} = $(dirname %kairo_bin)/kld -flavor darwin -arch arm64 -platform_version macos 11.0 11.0
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %{cc} -DNUMBER=1 -DFN=_start -o %t.d/one.o
// RUN: %{cc} -DNUMBER=2 -DFN=two_fn -o %t.d/two.o
// RUN: %{cc} -DALLOC -DFN=old_fn -o %t.d/old.o
// RUN: %{cc} -DFN=c_fn -o %t.d/c.o
// RUN: %llvm-ar rcs %t.d/libtwo.a %t.d/c.o %t.d/two.o

// RUN: { %{kld} %t.d/one.o %t.d/two.o -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: echo "%t.d/one.o %t.d/two.o" > %t.d/words.rsp
// RUN: { %{kld} @%t.d/words.rsp -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// TWO: kld: error: [[A:[^ ]*one[.]o]] was built for Kairo ABI 1, but [[B:[^ ]*two[.]o]] for Kairo ABI 2; rebuild [[A]] with the compiler that built [[B]]
// RUN: { %{kld} %t.d/old.o %t.d/one.o -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD: kld: error: {{[^ ]*}}old.o was built by a Kairo compiler that records no ABI number, but {{[^ ]*}}one.o for Kairo ABI 1

// The object that is the output is no input.
// RUN: cp %t.d/two.o %t.d/out.o
// RUN: %{kld} -r %t.d/one.o %t.d/c.o -o %t.d/out.o

// RUN: { %{kld} %t.d/one.o %t.d/libtwo.a -u two_fn -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MEMBER
// MEMBER: kld: error: {{[^ ]*}}one.o was built for Kairo ABI 1, but {{[^ ]*}}libtwo.a(two.o) for Kairo ABI 2
// RUN: { %{kld} %t.d/one.o -L %t.d -l two -u two_fn -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MEMBER
// RUN: test ! -e %t.d/a.exe
// RUN: %{kld} %t.d/one.o %t.d/libtwo.a -o %t.d/unused.exe > %t.d/unused.txt 2>&1
// RUN: test -e %t.d/unused.exe && test ! -s %t.d/unused.txt
// RUN: %{kld} %t.d/one.o --start-lib %t.d/two.o --end-lib -o %t.d/lazy.exe
// RUN: %{kld} %t.d/one.o -L%t.d -ltwo -o %t.d/unused-l.exe > %t.d/unused-l.txt 2>&1
// RUN: test -e %t.d/unused-l.exe && test ! -s %t.d/unused-l.txt

// lld-link and ld64.lld by hand.
// RUN: mkdir -p %t.d/coff %t.d/macho
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %S/../driver/inputs/abi_number.c -DNUMBER=1 -DFN=main -o %t.d/coff/one.o
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %S/../driver/inputs/abi_number.c -DNUMBER=2 -DFN=two_fn -o %t.d/coff/two.o
// RUN: %llvm-ar rcs %t.d/coff/libtwo.a %t.d/coff/two.o
// RUN: { %{coff} %t.d/coff/one.o %t.d/coff/two.o /out:%t.d/coff/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: { %{coff} %t.d/coff/one.o %t.d/coff/libtwo.a /include:two_fn /out:%t.d/coff/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MEMBER
// RUN: { %{coff} %t.d/coff/one.o /wholearchive:%t.d/coff/libtwo.a /out:%t.d/coff/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MEMBER
// RUN: test ! -e %t.d/coff/a.exe
// RUN: %{coff} %t.d/coff/one.o %t.d/coff/libtwo.a /out:%t.d/coff/unused.exe
// RUN: %clang_c --target=arm64-apple-macosx11.0 -c %S/../driver/inputs/abi_number.c -DNUMBER=1 -DFN=main -o %t.d/macho/one.o
// RUN: %clang_c --target=arm64-apple-macosx11.0 -c %S/../driver/inputs/abi_number.c -DNUMBER=2 -DFN=two_fn -o %t.d/macho/two.o
// RUN: %llvm-ar rcs %t.d/macho/libtwo.a %t.d/macho/two.o
// RUN: { %{macho} %t.d/macho/one.o %t.d/macho/two.o -o %t.d/macho/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: { %{macho} %t.d/macho/one.o %t.d/macho/libtwo.a -u _two_fn -o %t.d/macho/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MEMBER
// RUN: test ! -e %t.d/macho/a.exe
// RUN: %{macho} %t.d/macho/one.o %t.d/macho/libtwo.a -o %t.d/macho/unused.exe

// A link that the compiler hands to kld is compared once.
// RUN: { %kairo %t.d/one.o %t.d/libtwo.a --target=x86_64-linux-musl --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --linker-arg=--undefined=two_fn --linker-arg=-mllvm --linker-arg=-time-passes=false -o %t.d/once.exe 2>&1 || true; } | %FileCheck %s --check-prefix=ONCE
// ONCE-NOT: Kairo ABI 2
// ONCE: error [L008E]: {{[^ ]*}}one.o was built for Kairo ABI 1, but {{[^ ]*}}libtwo.a(two.o) for Kairo ABI 2
// ONCE-NOT: Kairo ABI 2
// RUN: test ! -e %t.d/once.exe
