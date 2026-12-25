// A Mach-O shared library with another ABI number is refused when the program
// takes a Kairo function from it, or when both have a weak definition of one, of
// which the loader keeps one. The sysroot is an empty directory: the links name no
// library of its own.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// DEFINE: %{cxx} = %clang_c --target=arm64-apple-macosx13.0 -c %S/inputs/abi_shared.cpp
// DEFINE: %{so} = %clang_c --target=arm64-apple-macosx13.0 -shared -nostdlib -fuse-ld=lld
// DEFINE: %{link} = %kairo --target=arm64-apple-macosx13.0 --sysroot-exact --sysroot=%t.d/empty --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs
// RUN: rm -rf %t.d && mkdir -p %t.d/empty
// RUN: %{cxx} -DNUMBER=255 -DPROGRAM=1 -o %t.d/c.o
// RUN: %{cxx} -DNUMBER=255 -DPROGRAM=2 -o %t.d/call.o
// RUN: %{cxx} -DNUMBER=255 -DPROGRAM=5 -o %t.d/both.o
// RUN: %{cxx} -DNUMBER=1 -DMANGLED -o %t.d/one.o
// RUN: %{cxx} -DNUMBER=1 -DBOTH -o %t.d/weak.o
// RUN: %{so} -Wl,-install_name,@rpath/libone.dylib %t.d/one.o -o %t.d/libone.dylib
// RUN: %{so} -Wl,-install_name,@rpath/libweak.dylib %t.d/weak.o -o %t.d/libweak.dylib

// RUN: { %{link} %t.d/call.o %t.d/libone.dylib -o %t.d/call.exe 2>&1 || true; } | %FileCheck %s --check-prefix=CALL
// RUN: { %{link} %t.d/call.o -L %t.d -l one -o %t.d/call.exe 2>&1 || true; } | %FileCheck %s --check-prefix=CALL
// CALL: error [L008E]: [[A:[^ ]*libone[.]dylib]] was built for Kairo ABI 1, but {{[^ ]*}}call.o for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/call.exe
// RUN: { %{link} %t.d/both.o %t.d/libweak.dylib -o %t.d/both.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: error [L008E]: [[A:[^ ]*libweak[.]dylib]] was built for Kairo ABI 1, but {{[^ ]*}}both.o for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/both.exe

// One that the linker leaves out, since the program takes nothing from it, is not.
// RUN: %{cxx} -DNUMBER=255 -DPROGRAM=4 -o %t.d/own.o
// RUN: { %{link} %t.d/own.o %t.d/libweak.dylib -o %t.d/own.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// OWN: error [L008E]: [[A:[^ ]*libweak[.]dylib]] was built for Kairo ABI 1, but {{[^ ]*}}own.o for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/own.exe
// RUN: %{link} %t.d/own.o --ld-flags=-dead_strip_dylibs %t.d/libweak.dylib -o %t.d/own.exe
// RUN: test -e %t.d/own.exe

// RUN: %{link} %t.d/c.o %t.d/libone.dylib -o %t.d/c.exe
// RUN: test -e %t.d/c.exe
// RUN: %{link} %t.d/c.o -L %t.d -l weak -o %t.d/c-l.exe
// RUN: test -e %t.d/c-l.exe
