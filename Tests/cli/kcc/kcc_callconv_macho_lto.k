// lld compiles the bitcode of an arm64 macOS link, and its backend calls a
// `nonlazybind` function through the GOT only under an option of its own:
// the link line gives the option when an input is bitcode, an object or a
// member of an archive, and only then. A word of the user's that names it
// stands alone.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-arm64-macosx, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kcc --target=arm64-apple-macosx11.0 -O2 -flto -c %S/inputs/callconv_got.c -o %t.d/bc.o
// RUN: %kcc --target=arm64-apple-macosx11.0 -O2 -c %S/inputs/callconv_got.c -o %t.d/obj.o
// RUN: %llvm-ar rcs %t.d/libbc.a %t.d/bc.o

// RUN: %kcc --target=arm64-apple-macosx11.0 -shared %t.d/bc.o -Xkairo --print-ld-args -o %t.d/a.dylib | %FileCheck %s --check-prefix=WORDS
// RUN: %kcc --target=arm64-apple-macosx11.0 -shared %t.d/libbc.a -Xkairo --print-ld-args -o %t.d/a.dylib | %FileCheck %s --check-prefix=WORDS
// WORDS: ld64.lld {{.*}}-mllvm -aarch64-macho-enable-nonlazybind{{$| }}

// RUN: %kcc --target=arm64-apple-macosx11.0 -shared %t.d/obj.o -Xkairo --print-ld-args -o %t.d/a.dylib | %FileCheck %s --check-prefix=NATIVE --implicit-check-not=nonlazybind
// NATIVE: ld64.lld

// RUN: %kcc --target=arm64-apple-macosx11.0 -shared %t.d/bc.o -Wl,-mllvm,-aarch64-macho-enable-nonlazybind=false -Xkairo --print-ld-args -o %t.d/a.dylib | %FileCheck %s --check-prefix=USER --implicit-check-not=nonlazybind
// USER: ld64.lld {{.*}}-mllvm -aarch64-macho-enable-nonlazybind=false

// RUN: %kcc --target=arm64-apple-macosx11.0 -shared %t.d/bc.o -Wl,-undefined,dynamic_lookup -o %t.d/a.dylib
// RUN: %objdump -d --no-show-raw-insn %t.d/a.dylib | %FileCheck %s --check-prefix=GOT
// GOT-LABEL: <_each>:
// GOT:       ldr x8,
// GOT-NEXT:  blr x8
