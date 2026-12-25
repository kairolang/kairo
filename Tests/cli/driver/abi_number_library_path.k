// A static library `-l` finds in one of the command line's `-L` directories
// is compared like one given by its path: every record of each member that the
// link takes.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-ar, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d/none %t.d/lib
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DALLOC -DFN=old_fn -o %t.d/old.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DFN=c_fn -o %t.d/c.o
// RUN: %kairo -c %S/inputs/other_unit.k --target=x86_64-linux-musl -o %t.d/other.o --cache-dir %t.d/k1
// RUN: %llvm-ar rcs %t.d/lib/libfirst.a %t.d/c.o %t.d/old.o
// RUN: %llvm-ar rcs %t.d/lib/libsame.a %t.d/c.o %t.d/other.o

// RUN: { %kairo %s --target=x86_64-linux-musl -L %t.d/none -L %t.d/lib -l first --linker-arg=--undefined=old_fn -o %t.d/a.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --target=x86_64-linux-musl -L %t.d/none -L %t.d/lib -l static:first --linker-arg=--undefined=old_fn -o %t.d/a.exe --cache-dir %t.d/k3 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --target=x86_64-linux-musl -L %t.d/none -L %t.d/lib -l :libfirst.a --linker-arg=--undefined=old_fn -o %t.d/a.exe --cache-dir %t.d/k4 2>&1 || true; } | %FileCheck %s
// CHECK: error [L008E]: [[A:[^ ]*lib[/\\]libfirst\.a\(old\.o\)]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// RUN: test ! -e %t.d/a.exe

// RUN: %kairo %s --target=x86_64-linux-musl -L %t.d/lib -l same -o %t.d/same.exe --cache-dir %t.d/k5
// RUN: %t.d/same.exe

// An object compiled as if no file set the global allocator, beside a library
// with a file that does: refused when the link takes that file.
// RUN: %kairo -c %S/../../alloc/inputs/sga_setter.k -I %S/../../alloc --emit-scope=inputs --target=x86_64-linux-musl -o %t.d/setter.o --cache-dir %t.d/k6
// RUN: %llvm-ar rcs %t.d/lib/libsetter.a %t.d/setter.o
// RUN: %kairo -c %s --target=x86_64-linux-musl -o %t.d/main.o --cache-dir %t.d/k7
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/main.o --kairo-lib --target=x86_64-linux-musl -L %t.d/lib -l setter --linker-arg=--undefined=kairo_global_alloc -o %t.d/setter.exe --cache-dir %t.d/k7 2>&1 || true; } | %FileCheck %s --check-prefix=SETTER
// SETTER: error [L008E]: {{[^ ]*[/\\]}}libsetter.a(setter.o) sets the global allocator, but {{[^ ]*}}.o was compiled without __KAIRO_GLOBAL_ALLOCATOR_SET__
// RUN: test ! -e %t.d/setter.exe
