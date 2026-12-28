// The Kairo library's objects are offered to a link, which takes the ones it needs.
// A program from a compiler with another ABI number is refused when it takes one.
// Each flavor of lld lists what it takes in words of its own: a flavor that
// fails here has changed them (Link::_files_taken, LinkABI::_taken).

import std::io

fn main() -> i32 {
    io::println("takes the library's io")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// CHECK: error [L008E]: this compiler builds for Kairo ABI {{[0-9]+}}, but [[A:[^ ]*[.]o]] was built for Kairo ABI 9; use the compiler that built [[A]]

// ELF.
// RUN: %kairo -c %s --target=x86_64-linux-musl -o %t.d/musl.o --cache-dir %t.d/k
// RUN: python3 %S/inputs/set_abi_number.py %t.d/musl.o
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/musl.o --kairo-lib --target=x86_64-linux-musl -o %t.d/musl.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.d/musl.exe

// MinGW.
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo -c %s --target=x86_64-windows-gnu -o %t.d/gnu.o --cache-dir %t.d/k %}
// RUN: %if sysroot-x86_64-windows-gnu %{ python3 %S/inputs/set_abi_number.py %t.d/gnu.o %}
// RUN: %if sysroot-x86_64-windows-gnu %{ { env KAIRO_NO_CACHE=0 %kairo %t.d/gnu.o --kairo-lib --target=x86_64-windows-gnu -o %t.d/gnu.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s %}
// RUN: %if sysroot-x86_64-windows-gnu %{ test ! -e %t.d/gnu.exe %}

// COFF.
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo -c %s --target=x86_64-windows-msvc -o %t.d/msvc.o --cache-dir %t.d/k %}
// RUN: %if sysroot-x86_64-windows-msvc %{ python3 %S/inputs/set_abi_number.py %t.d/msvc.o %}
// RUN: %if sysroot-x86_64-windows-msvc %{ { env KAIRO_NO_CACHE=0 %kairo %t.d/msvc.o --kairo-lib --target=x86_64-windows-msvc -o %t.d/msvc.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s %}
// RUN: %if sysroot-x86_64-windows-msvc %{ test ! -e %t.d/msvc.exe %}

// Mach-O.
// RUN: %if sysroot-arm64-macosx %{ %kairo -c %s --target=arm64-apple-macosx -o %t.d/macho.o --cache-dir %t.d/k %}
// RUN: %if sysroot-arm64-macosx %{ python3 %S/inputs/set_abi_number.py %t.d/macho.o %}
// RUN: %if sysroot-arm64-macosx %{ { env KAIRO_NO_CACHE=0 %kairo %t.d/macho.o --kairo-lib --target=arm64-apple-macosx -o %t.d/macho.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s %}
// RUN: %if sysroot-arm64-macosx %{ test ! -e %t.d/macho.exe %}

// wasm.
// RUN: %if sysroot-wasm32-wasi %{ %kairo -c %s --target=wasm32-wasi -o %t.d/wasm.o --cache-dir %t.d/k %}
// RUN: %if sysroot-wasm32-wasi %{ python3 %S/inputs/set_abi_number.py %t.d/wasm.o %}
// RUN: %if sysroot-wasm32-wasi %{ { env KAIRO_NO_CACHE=0 %kairo %t.d/wasm.o --kairo-lib --target=wasm32-wasi -o %t.d/wasm.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s %}
// RUN: %if sysroot-wasm32-wasi %{ test ! -e %t.d/wasm.exe %}

// One that takes none links, and the link prints nothing.
// RUN: echo 'fn main() -> i32 { return 0 }' > %t.d/none.k
// RUN: %kairo -c %t.d/none.k --target=x86_64-linux-musl -o %t.d/none.o --cache-dir %t.d/k
// RUN: python3 %S/inputs/set_abi_number.py %t.d/none.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/none.o --kairo-lib --target=x86_64-linux-musl -o %t.d/none.exe --cache-dir %t.d/k > %t.d/none.txt 2>&1
// RUN: %t.d/none.exe
// RUN: test ! -s %t.d/none.txt
