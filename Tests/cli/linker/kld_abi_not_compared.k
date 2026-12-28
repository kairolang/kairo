// Of the files a link names beside its inputs only the objects it takes are
// compared for the Kairo ABI. A shared library can offer a C interface alone,
// and a file that lld only reads, or copies as data, is no part of the program.
// Each link here has a file of another ABI that says nothing, so it succeeds.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kld, clang, llvm-ar
// DEFINE: %{obj} = -c %S/../driver/inputs/abi_number.c
// DEFINE: %{elf} = $(dirname %kairo_bin)/kld -flavor gnu
// DEFINE: %{coff} = $(dirname %kairo_bin)/kld -flavor link /entry:main /subsystem:console /nodefaultlib
// DEFINE: %{macho} = $(dirname %kairo_bin)/kld -flavor darwin -arch arm64 -platform_version macos 11.0 11.0
// DEFINE: %{wasm} = $(dirname %kairo_bin)/kld -flavor wasm
// RUN: rm -rf %t.d && mkdir -p %t.d/coff/a %t.d/coff/b %t.d/coff/out %t.d/macho %t.d/wasm
// RUN: %clang_c --target=x86_64-linux-musl %{obj} -DNUMBER=1 -DALLOC=2 -DFN=_start -o %t.d/one.o
// RUN: %clang_c --target=x86_64-linux-musl %{obj} -DNUMBER=2 -DALLOC -fPIC -DFN=two_fn -o %t.d/two.o
// RUN: %clang_c --target=x86_64-linux-musl %{obj} -DFN=c_fn -o %t.d/c.o

// A shared library whose objects do not know of the program's allocator, by
// kld's own words and by a raw linker word.
// RUN: %{elf} -shared %t.d/two.o -o %t.d/libtwo.so
// RUN: %{elf} %t.d/one.o %t.d/libtwo.so -o %t.d/shared.exe
// RUN: %kairo %t.d/one.o --linker-arg=-Bdynamic --linker-arg=%t.d/libtwo.so --target=x86_64-linux-musl --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -o %t.d/raw.exe
// RUN: test -e %t.d/raw.exe

// Data, until the format changes back.
// RUN: %{elf} %t.d/one.o -b binary %t.d/two.o -b default %t.d/c.o -o %t.d/b.exe
// RUN: %{elf} %t.d/one.o --format=binary %t.d/two.o --format=default -o %t.d/format.exe
// RUN: { %{elf} -b binary %t.d/c.o -b default %t.d/one.o %t.d/two.o -o %t.d/after.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// TWO: kld: error: {{[^ ]*}}one.o was built for Kairo ABI 1, but {{[^ ]*}}two.o for Kairo ABI 2

// A file that lld opens another in place of.
// RUN: %{elf} %t.d/one.o %t.d/two.o --remap-inputs=%t.d/two.o=%t.d/c.o -o %t.d/remap.exe
// RUN: test -e %t.d/remap.exe

// The program that loads a bundle.
// RUN: %clang_c --target=arm64-apple-macosx11.0 %{obj} -DNUMBER=1 -DFN=main -o %t.d/macho/one.o
// RUN: %clang_c --target=arm64-apple-macosx11.0 %{obj} -DNUMBER=2 -DFN=main -o %t.d/macho/main.o
// RUN: %clang_c --target=arm64-apple-macosx11.0 %{obj} -DNUMBER=2 -DFN=two_fn -o %t.d/macho/two.o
// RUN: %{macho} %t.d/macho/main.o -o %t.d/macho/loader
// RUN: %{macho} -bundle -bundle_loader %t.d/macho/loader %t.d/macho/one.o -o %t.d/macho/one.bundle
// RUN: test -e %t.d/macho/one.bundle

// A lazy object that the link leaves out.
// RUN: %{macho} %t.d/macho/one.o --start-lib %t.d/macho/two.o --end-lib -o %t.d/macho/lazy.exe
// RUN: %clang_c --target=x86_64-pc-windows-msvc %{obj} -DNUMBER=1 -DFN=main -o %t.d/coff/one.o
// RUN: %clang_c --target=x86_64-pc-windows-msvc %{obj} -DNUMBER=2 -DFN=two_fn -o %t.d/coff/two.o
// RUN: %{coff} %t.d/coff/one.o /start-lib %t.d/coff/two.o /end-lib /out:%t.d/coff/lazy.exe
// RUN: %clang_c --target=wasm32-unknown-unknown %{obj} -DNUMBER=1 -DFN=_start -o %t.d/wasm/one.o
// RUN: %clang_c --target=wasm32-unknown-unknown %{obj} -DNUMBER=2 -DFN=two_fn -o %t.d/wasm/two.o
// RUN: %{wasm} %t.d/wasm/one.o --start-lib %t.d/wasm/two.o --end-lib -o %t.d/wasm/lazy.wasm
// The same object when it is taken.
// RUN: { %{coff} %t.d/coff/one.o /start-lib %t.d/coff/two.o /end-lib /include:two_fn /out:%t.d/coff/taken.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: { %{macho} %t.d/macho/one.o --start-lib %t.d/macho/two.o --end-lib -u _two_fn -o %t.d/macho/taken.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: { %{wasm} %t.d/wasm/one.o --start-lib %t.d/wasm/two.o --end-lib -u two_fn -o %t.d/wasm/taken.wasm 2>&1 || true; } | %FileCheck %s --check-prefix=TWO

// lld-link's list has no directory: of two libraries of one name, with a member
// of one name in each, it does not say which the link took. Here it is the C one.
// RUN: cp %t.d/coff/two.o %t.d/coff/a/x.o
// RUN: %clang_c --target=x86_64-pc-windows-msvc %{obj} -DFN=c_fn -o %t.d/coff/b/x.o
// RUN: %llvm-ar rcs %t.d/coff/a/foo.lib %t.d/coff/a/x.o
// RUN: %llvm-ar rcs %t.d/coff/b/foo.lib %t.d/coff/b/x.o
// RUN: %{coff} %t.d/coff/one.o %t.d/coff/a/foo.lib %t.d/coff/b/foo.lib /include:c_fn /out:%t.d/coff/names.exe 2>&1 | %FileCheck %s --check-prefix=NAMES
// NAMES: kld: warning: the linker's list does not tell two members of one name apart, so this link is not refused: {{[^ ]*}}one.o was built for Kairo ABI 1, but {{[^ ]*}}foo.lib(x.o) for Kairo ABI 2
// RUN: test -e %t.d/coff/names.exe
// With another ABI in both the link has one for certain.
// RUN: mkdir -p %t.d/coff/c && cp %t.d/coff/a/foo.lib %t.d/coff/c/foo.lib
// RUN: { %{coff} %t.d/coff/one.o %t.d/coff/a/foo.lib %t.d/coff/c/foo.lib /include:two_fn /out:%t.d/coff/both.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: kld: error: {{[^ ]*}}one.o was built for Kairo ABI 1, but {{[^ ]*}}foo.lib(x.o) for Kairo ABI 2

// Both of one name, taken: the list has two lines.
// RUN: { %{coff} %t.d/coff/one.o %t.d/coff/a/foo.lib %t.d/coff/b/foo.lib /include:c_fn /include:two_fn /out:%t.d/coff/two.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// The list has a thin archive's member as a file, which is none of foo.lib.
// RUN: mkdir -p %t.d/coff/thin
// RUN: %clang_c --target=x86_64-pc-windows-msvc %{obj} -DFN=thin_fn -o %t.d/coff/thin/x.o
// RUN: %llvm-ar rcsT %t.d/coff/thin/t.lib %t.d/coff/thin/x.o
// RUN: %{coff} %t.d/coff/one.o %t.d/coff/a/foo.lib %t.d/coff/b/foo.lib %t.d/coff/thin/t.lib /include:c_fn /include:thin_fn /out:%t.d/coff/three.exe 2>&1 | %FileCheck %s --check-prefix=NAMES
// RUN: test -e %t.d/coff/three.exe
// RUN: %{coff} %t.d/coff/one.o %t.d/coff/a/foo.lib %t.d/coff/thin/t.lib /include:thin_fn /out:%t.d/coff/thin.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{warning|error}}
// RUN: test -e %t.d/coff/thin.exe

// One archive with two members of one name, the second from C, and others.
// RUN: mkdir -p %t.d/k %t.d/c
// RUN: %clang_c --target=x86_64-linux-musl %{obj} -DALLOC -DFN=k_fn -o %t.d/k/util.o
// RUN: cp %t.d/c.o %t.d/c/util.o
// RUN: %clang_c --target=x86_64-linux-musl %{obj} -DALLOC -DFN=other_fn -o %t.d/k/other.o
// RUN: %clang_c --target=x86_64-linux-musl %{obj} -DNUMBER=1 -DALLOC -DFN=alloc_fn -o %t.d/k/alloc.o
// RUN: %llvm-ar qcs %t.d/libm.a %t.d/k/util.o %t.d/c/util.o %t.d/k/other.o %t.d/k/alloc.o
// RUN: { %{elf} %t.d/one.o %t.d/libm.a -u k_fn -u c_fn -u other_fn -o %t.d/all.exe 2>&1 || true; } | %FileCheck %s --check-prefix=UTIL
// RUN: { %{elf} %t.d/one.o %t.d/libm.a %t.d/libm.a -u k_fn -u c_fn -o %t.d/twice.exe 2>&1 || true; } | %FileCheck %s --check-prefix=UTIL
// RUN: { %{elf} %t.d/one.o %t.d/libm.a %t.d/./libm.a -u k_fn -u c_fn -o %t.d/spelling.exe 2>&1 || true; } | %FileCheck %s --check-prefix=UTIL
// UTIL: kld: error: {{[^ ]*}}libm.a(util.o) was built by a Kairo compiler that records no ABI number, but {{[^ ]*}}one.o for Kairo ABI 1
// The link can lack the first that disagrees, but not the one behind it.
// RUN: { %{elf} %t.d/one.o %t.d/libm.a -u c_fn -u other_fn -o %t.d/other.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OTHER
// OTHER-NOT: util.o
// OTHER: kld: error: {{[^ ]*}}libm.a(other.o) was built by a Kairo compiler that records no ABI number, but {{[^ ]*}}one.o for Kairo ABI 1
// RUN: { %{elf} %t.d/one.o %t.d/libm.a -u c_fn -u alloc_fn -o %t.d/alloc.exe 2>&1 || true; } | %FileCheck %s --check-prefix=ALLOC
// ALLOC-NOT: util.o
// ALLOC: kld: error: {{[^ ]*}}one.o sets the global allocator, but {{[^ ]*}}libm.a(alloc.o) was compiled without
// RUN: test ! -e %t.d/alloc.exe

// With no /out: lld-link names the output after the first input. A refusal
// removes it.
// RUN: cd %t.d/coff/out && { %{coff} ../one.o ../a/foo.lib /include:two_fn 2>&1 || true; } | %FileCheck %s --check-prefix=FIRST
// FIRST: kld: error: ../one.o was built for Kairo ABI 1, but ../a/foo.lib(x.o) for Kairo ABI 2
// RUN: test ! -e %t.d/coff/out/one.exe

// -out-implib is no -o to the MinGW driver.
// RUN: cd %t.d/coff/out && { %{elf} -m i386pep -e main ../one.o ../a/foo.lib --undefined=two_fn -shared -out-implib imp.a 2>&1 || true; } | %FileCheck %s --check-prefix=FIRST
// RUN: test ! -e %t.d/coff/out/a.dll
