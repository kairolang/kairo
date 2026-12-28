// Which file `-l foo` names depends on the target, and only the one the link
// takes is compared for its Kairo ABI number, here each time with a name that has
// the linker take its member. The sysroot is an empty directory:
// the links name no library of its own.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-ar
// DEFINE: %{link} = %kairo --sysroot-exact --sysroot=%t.d/empty --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs
// RUN: rm -rf %t.d && mkdir -p %t.d/empty

// For MinGW an import library before a static one, and foo.lib last.
// RUN: mkdir -p %t.d/gnu/one %t.d/gnu/two
// RUN: %clang_c --target=x86_64-w64-windows-gnu -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=main -o %t.d/gnu/main.o
// RUN: %clang_c --target=x86_64-w64-windows-gnu -c %S/inputs/abi_number.c -DNUMBER=1 -DFN=b_fn -o %t.d/gnu/b.o
// RUN: %llvm-ar rcs %t.d/gnu/one/libfoo.dll.a %t.d/gnu/b.o
// RUN: %llvm-ar rcs %t.d/gnu/one/libfoo.a %t.d/gnu/b.o
// RUN: %llvm-ar rcs %t.d/gnu/one/foo.lib %t.d/gnu/b.o
// RUN: %llvm-ar rcs %t.d/gnu/two/foo.lib %t.d/gnu/b.o
// RUN: { %{link} --target=x86_64-w64-windows-gnu %t.d/gnu/main.o -L %t.d/gnu/one -l foo --linker-arg=--undefined=b_fn -o %t.d/gnu/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GNU
// GNU: error [L008E]: [[A:[^ ]*one[/\\]libfoo\.dll\.a\(b\.o\)]] was built for Kairo ABI 1, but {{[^ ]*}}main.o for Kairo ABI 255; rebuild [[A]]
// RUN: { %{link} --target=x86_64-w64-windows-gnu %t.d/gnu/main.o -L %t.d/gnu/one -l static:foo --linker-arg=--undefined=b_fn -o %t.d/gnu/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GNU-STATIC
// GNU-STATIC: error [L008E]: [[A:[^ ]*one[/\\]libfoo\.a\(b\.o\)]] was built for Kairo ABI 1, but {{[^ ]*}}main.o for Kairo ABI 255; rebuild [[A]]
// RUN: { %{link} --target=x86_64-w64-windows-gnu %t.d/gnu/main.o -L %t.d/gnu/two -l foo --linker-arg=--undefined=b_fn -o %t.d/gnu/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GNU-LIB
// GNU-LIB: error [L008E]: [[A:[^ ]*two[/\\]foo\.lib\(b\.o\)]] was built for Kairo ABI 1, but {{[^ ]*}}main.o for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/gnu/a.exe

// For MSVC it is foo.lib alone, in the working directory before the -L ones.
// RUN: mkdir -p %t.d/msvc/here %t.d/msvc/one
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=main -o %t.d/msvc/main.o
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %S/inputs/abi_number.c -DNUMBER=1 -DFN=b_fn -o %t.d/msvc/b.o
// RUN: %llvm-ar rcs %t.d/msvc/here/bar.lib %t.d/msvc/b.o
// RUN: %llvm-ar rcs %t.d/msvc/one/bar.lib %t.d/msvc/b.o
// RUN: %llvm-ar rcs %t.d/msvc/one/foo.lib %t.d/msvc/b.o
// RUN: %llvm-ar rcs %t.d/msvc/one/libfoo.a %t.d/msvc/b.o
// RUN: { %{link} --freestanding --target=x86_64-pc-windows-msvc %t.d/msvc/main.o -L %t.d/msvc/one -l foo --linker-arg=/include:b_fn -o %t.d/msvc/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MSVC
// MSVC: error [L008E]: [[A:[^ ]*one[/\\]foo\.lib\(b\.o\)]] was built for Kairo ABI 1, but {{[^ ]*}}main.o for Kairo ABI 255; rebuild [[A]]
// RUN: cd %t.d/msvc/here && { %{link} --freestanding --target=x86_64-pc-windows-msvc %t.d/msvc/main.o -L %t.d/msvc/one -l bar --linker-arg=/include:b_fn -o %t.d/msvc/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MSVC-HERE
// MSVC-HERE: error [L008E]: bar.lib(b.o) was built for Kairo ABI 1, but {{[^ ]*}}main.o for Kairo ABI 255; rebuild bar.lib(b.o)
// RUN: test ! -e %t.d/msvc/a.exe

// For Mach-O the shared library beside a static one, whose number is not
// compared.
// RUN: mkdir -p %t.d/macho/one
// RUN: %clang_c --target=arm64-apple-macosx11.0 -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=main -o %t.d/macho/main.o
// RUN: %clang_c --target=arm64-apple-macosx11.0 -c %S/inputs/abi_number.c -DNUMBER=1 -DFN=b_fn -o %t.d/macho/b.o
// RUN: %llvm-ar rcs %t.d/macho/one/libfoo.a %t.d/macho/b.o
// RUN: %clang_c --target=arm64-apple-macosx11.0 -shared -nostdlib -fuse-ld=lld -Wl,-install_name,@rpath/libfoo.dylib %t.d/macho/b.o -o %t.d/macho/one/libfoo.dylib
// RUN: { %{link} --target=arm64-apple-macosx11.0 %t.d/macho/main.o -L %t.d/macho/one -l static:foo --linker-arg=-u --linker-arg=_b_fn -o %t.d/macho/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=MACHO
// MACHO: error [L008E]: [[A:[^ ]*one[/\\]libfoo\.a\(b\.o\)]] was built for Kairo ABI 1, but {{[^ ]*}}main.o for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/macho/a.exe
// RUN: %{link} --target=arm64-apple-macosx11.0 %t.d/macho/main.o -L %t.d/macho/one -l foo -o %t.d/macho/b.exe
// RUN: test -e %t.d/macho/b.exe
