// The crash handler that a DLL exports is a shared library's: `kcc -###` gives a
// C++ host rt/check_fail.c's object, whose checks end there. 32-bit x86 exports
// the name without the underscore its objects have. A C host calls no check. An
// import library in the long form is a library too, though its members are
// objects. An export table that counts names past the file's end says nothing,
// and neither does a library that is no object at all.

fn main() { }

// HOST: {{lld.* .*host\.o(bj)? .*handler\.(dll|a) .*<kairo-library>/(check_fail\.o|libkairo\.a)}}
// NONE: {{lld.* .*host\.o(bj)? }}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, clang, llvm-ar
// DEFINE: %{bare} = --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --no-entry --shared
// DEFINE: %{none} = %FileCheck %s --check-prefix=NONE --implicit-check-not=check_fail
// RUN: rm -rf %t.d && mkdir -p %t.d/x64 %t.d/x86 %t.d/gnu %t.d/gnu32
// RUN: echo '__declspec(dllexport) void kairo_crash_handler(void) {} int DllMainCRTStartup(void) { return 1; }' > %t.d/handler.c
// RUN: echo 'int main() {}' > %t.d/host.cc && cp %t.d/host.cc %t.d/host.c
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %t.d/handler.c -o %t.d/x64/handler.o
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %{bare} --target x86_64-pc-windows-msvc %t.d/x64/handler.o -o %t.d/x64/handler.dll %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc '-###' --target=x86_64-pc-windows-msvc %t.d/host.cc %t.d/x64/handler.dll 2>&1 | %FileCheck %s --check-prefix=HOST %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc '-###' --target=x86_64-pc-windows-msvc %t.d/host.c %t.d/x64/handler.dll 2>&1 | %{none} %}
// RUN: %clang_c --target=i686-pc-windows-msvc -c %t.d/handler.c -o %t.d/x86/handler.o
// RUN: %if sysroot-i686-windows-msvc %{ %kairo %{bare} --target i686-pc-windows-msvc %t.d/x86/handler.o -o %t.d/x86/handler.dll %}
// RUN: %if sysroot-i686-windows-msvc %{ %kcc '-###' --target=i686-pc-windows-msvc %t.d/host.cc %t.d/x86/handler.dll 2>&1 | %FileCheck %s --check-prefix=HOST %}
// RUN: %clang_c --target=x86_64-w64-windows-gnu -c %t.d/handler.c -o %t.d/gnu/handler.o
// RUN: %kairo %{bare} --target x86_64-w64-windows-gnu %t.d/gnu/handler.o -o %t.d/gnu/handler.dll
// RUN: %if sysroot-x86_64-windows-gnu %{ %kcc '-###' --target=x86_64-w64-windows-gnu %t.d/host.cc %t.d/gnu/handler.dll 2>&1 | %FileCheck %s --check-prefix=HOST %}
// RUN: %clang_c --target=i686-w64-windows-gnu -c %t.d/handler.c -o %t.d/gnu32/handler.o
// RUN: %kairo %{bare} --target i686-w64-windows-gnu %t.d/gnu32/handler.o -o %t.d/gnu32/handler.dll
// RUN: %if sysroot-i686-windows-gnu %{ %kcc '-###' --target=i686-w64-windows-gnu %t.d/host.cc %t.d/gnu32/handler.dll 2>&1 | %FileCheck %s --check-prefix=HOST %}
// RUN: %if sysroot-x86_64-windows-msvc %{ python3 %S/inputs/object_files.py endless-exports %t.d/endless.dll %t.d/x64/handler.dll %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc '-###' --target=x86_64-pc-windows-msvc %t.d/host.cc %t.d/endless.dll 2>&1 | %{none} %}
// RUN: echo kairo_crash_handler > %t.d/torn.dll
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc '-###' --target=x86_64-pc-windows-msvc %t.d/host.cc %t.d/torn.dll 2>&1 | %{none} %}
// RUN: echo 'void kairo_crash_handler(void) {} __attribute__((section(".idata$5"))) void *slot = kairo_crash_handler;' > %t.d/long.c
// RUN: %clang_c --target=x86_64-w64-windows-gnu -c %t.d/long.c -o %t.d/gnu/long.o && %llvm-ar rcs %t.d/gnu/handler.a %t.d/gnu/long.o
// RUN: %if sysroot-x86_64-windows-gnu %{ %kcc '-###' --target=x86_64-w64-windows-gnu %t.d/host.cc %t.d/gnu/handler.a 2>&1 | %FileCheck %s --check-prefix=HOST %}
