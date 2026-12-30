// A universal Mach-O file is what its part for the target's architecture is:
// the Kairo ABI number of an object or a static library there is compared, that
// of a shared library is not. The other parts are no part of the link.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-ar, sysroot-arm64-macosx
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c --target=arm64-apple-macosx11.0 -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=new_fn -o %t.d/arm.o
// RUN: %clang_c --target=x86_64-apple-macosx11.0 -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=new_fn -o %t.d/x86.o
// RUN: %clang_c --target=arm64-apple-macosx11.0 -shared -nostdlib -fuse-ld=lld -Wl,-install_name,@rpath/libnew.dylib %t.d/arm.o -o %t.d/arm.dylib
// RUN: %clang_c --target=x86_64-apple-macosx11.0 -shared -nostdlib -fuse-ld=lld -Wl,-install_name,@rpath/libnew.dylib %t.d/x86.o -o %t.d/x86.dylib
// RUN: %llvm-ar rcs %t.d/arm.a %t.d/arm.o
// RUN: %llvm-ar rcs %t.d/x86.a %t.d/x86.o
// RUN: python3 %S/../../codegen/handlers/inputs/object_files.py universal %t.d/new.o x86_64:%t.d/x86.o arm64:%t.d/arm.o
// RUN: python3 %S/../../codegen/handlers/inputs/object_files.py universal %t.d/new.a x86_64:%t.d/x86.a arm64:%t.d/arm.a
// RUN: python3 %S/../../codegen/handlers/inputs/object_files.py universal %t.d/libnew.dylib x86_64:%t.d/x86.dylib arm64:%t.d/arm.dylib

// RUN: { %kairo %s --target=arm64-apple-macosx11.0 %t.d/new.o -o %t.d/object.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --check-prefix=OBJECT
// OBJECT: error [L008E]: this compiler builds for Kairo ABI {{[0-9]+}}, but [[B:[^ ]*new\.o]] was built for Kairo ABI 255; use the compiler that built [[B]]
// RUN: test ! -e %t.d/object.exe
// RUN: { %kairo %s --target=arm64-apple-macosx11.0 %t.d/new.a --linker-arg=-u --linker-arg=_new_fn -o %t.d/library.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --check-prefix=LIBRARY
// LIBRARY: error [L008E]: this compiler builds for Kairo ABI {{[0-9]+}}, but [[B:[^ ]*new\.a\(arm\.o\)]] was built for Kairo ABI 255; use the compiler that built [[B]]
// RUN: test ! -e %t.d/library.exe
// RUN: %kairo %s --target=arm64-apple-macosx11.0 %t.d/libnew.dylib -o %t.d/dylib.exe --cache-dir %t.d/k
// RUN: test -e %t.d/dylib.exe

// A part for another architecture, built for another ABI.
// RUN: %kairo -c %S/inputs/other_unit.k --target=arm64-apple-macosx11.0 -o %t.d/other.o --cache-dir %t.d/k
// RUN: python3 %S/../../codegen/handlers/inputs/object_files.py universal %t.d/mixed.o x86_64:%t.d/x86.o arm64:%t.d/other.o
// RUN: %kairo %s --target=arm64-apple-macosx11.0 %t.d/mixed.o -o %t.d/mixed.exe --cache-dir %t.d/k
// RUN: test -e %t.d/mixed.exe
