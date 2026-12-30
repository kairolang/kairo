// Of two shared libraries with the function that a program refers to weakly, the
// first is of the program's ABI number and --as-needed leaves it out. The loader
// then takes the function from the second, so the second is the one compared.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// DEFINE: %{cxx} = %clang_c --target=x86_64-linux-gnu -fPIC -c %S/inputs/abi_shared.cpp
// DEFINE: %{so} = %clang_c --target=x86_64-linux-gnu -shared -nostdlib -fuse-ld=lld
// DEFINE: %{link} = %kairo --target=x86_64-linux-gnu --cache-dir %t.d/k %t.d/weak.o --linker-arg=--as-needed
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %{cxx} -DNUMBER=254 -DPROGRAM=16 -o %t.d/weak.o
// RUN: %{cxx} -DNUMBER=254 -DMANGLED -o %t.d/same.o
// RUN: %{cxx} -DNUMBER=255 -DMANGLED -o %t.d/new.o
// RUN: %{so} %t.d/same.o -o %t.d/libsame.so
// RUN: %{so} %t.d/new.o -o %t.d/libnew.so

// RUN: { %{link} --linker-arg=%t.d/libsame.so --linker-arg=--no-as-needed %t.d/libnew.so -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s
// CHECK: error [L008E]: [[A:[^ ]*weak[.]o]] was built for Kairo ABI 254, but {{[^ ]*}}libnew.so for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/a.exe

// The other way round, the second is of the program's number and the first is not
// loaded: the program links and has the function.
// RUN: %{link} --linker-arg=%t.d/libnew.so --linker-arg=--no-as-needed %t.d/libsame.so -o %t.d/b.exe
// RUN: { %t.d/b.exe; test $? -eq 1; }
