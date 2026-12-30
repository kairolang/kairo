// The objects that a link takes from a static library are compared as the ones it
// is given are, and a message names the member. One the link does not take says
// nothing, and neither does a shared library that the program uses only C
// functions of.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-ar, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DALLOC -DFN=old_fn -o %t.d/old.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=new_fn -o %t.d/new.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DFN=c_fn -o %t.d/c.o
// RUN: %kairo -c %s --target=x86_64-linux-musl -o %t.d/main.o --cache-dir %t.d/k1
// RUN: %llvm-ar rcs %t.d/libold.a %t.d/c.o %t.d/old.o
// RUN: %llvm-ar rcs %t.d/libmain.a %t.d/c.o %t.d/main.o

// No name of old.o is called: it is no part of the program. The link that finds
// out prints no more than any other.
// RUN: %kairo %s --target=x86_64-linux-musl %t.d/libold.a -o %t.d/unused.exe --cache-dir %t.d/k2 > %t.d/unused.txt 2>&1
// RUN: %t.d/unused.exe
// RUN: %FileCheck %s --check-prefix=UNUSED --allow-empty --input-file=%t.d/unused.txt
// UNUSED-NOT: {{[.](a|o)|error|warning}}

// Called, it is refused after the link, and the program at that path is gone, an
// earlier one too.
// RUN: cp %t.d/unused.exe %t.d/old.exe
// RUN: { %kairo %s --target=x86_64-linux-musl %t.d/libold.a --linker-arg=--undefined=old_fn -o %t.d/old.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD: error [L008E]: [[A:[^ ]*libold\.a\(old\.o\)]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// RUN: test ! -e %t.d/old.exe

// Beside the linker's own error in a link that fails too.
// RUN: { %kairo %s --target=x86_64-linux-musl %t.d/libold.a --linker-arg=--undefined=old_fn --linker-arg=--defsym=x=no_such_fn -o %t.d/fail.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=FAIL
// FAIL: error [L008E]: {{[^ ]*}}libold.a(old.o) was built by a Kairo compiler that records no ABI number
// FAIL: no_such_fn
// RUN: test ! -e %t.d/fail.exe

// A caller that asks for the list gets it.
// RUN: %kairo %s --target=x86_64-linux-musl %t.d/libold.a --linker-arg=--trace -o %t.d/trace.exe --cache-dir %t.d/k2 2>&1 | %FileCheck %s --check-prefix=TRACE
// TRACE: libc.a({{.*}}.{{l?}}o)

// The members of a thin archive, files of their own, are compared as well, and
// a message gives the path the archive has for one.
// RUN: %llvm-ar rcsT %t.d/libthin.a %t.d/c.o %t.d/old.o
// RUN: { %kairo %s --target=x86_64-linux-musl %t.d/libthin.a --linker-arg=--undefined=old_fn -o %t.d/thin.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=THIN
// THIN: error [L008E]: [[A:[^ ]*libthin\.a\([^ ]*old\.o\)]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// RUN: test ! -e %t.d/thin.exe

// Two libraries of one name with members of one name: only the one the link
// takes counts.
// RUN: mkdir -p %t.d/two
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DFN=other_fn -o %t.d/two/old.o
// RUN: %llvm-ar rcs %t.d/two/libold.a %t.d/two/old.o
// RUN: %kairo %s --target=x86_64-linux-musl %t.d/libold.a %t.d/two/libold.a --linker-arg=--undefined=other_fn -o %t.d/two.exe --cache-dir %t.d/k2
// RUN: %t.d/two.exe

// RUN: %kairo %t.d/c.o %t.d/libmain.a --target=x86_64-linux-musl --kairo-lib -o %t.d/same.exe --cache-dir %t.d/k3
// RUN: %t.d/same.exe

// RUN: %if sysroot-x86_64-linux-gnu %{ %clang_c --target=x86_64-linux-gnu -fPIC -shared -nostdlib -fuse-ld=lld %t.d/new.o -o %t.d/libnew.so %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %s --target=x86_64-linux-gnu %t.d/libnew.so -o %t.d/shared.exe --cache-dir %t.d/k4 %}
// RUN: %if sysroot-x86_64-linux-gnu %{ test -e %t.d/shared.exe %}
