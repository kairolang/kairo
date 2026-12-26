// A shared library given by path to a link built with the oom handler's define.
// An ELF library's calls of oom_retry bind to the program's, so one compiled
// without the define is refused like an object. A version script that keeps the
// runtime local leaves the library its own. A Mach-O dylib and a DLL bind their
// own too, and link.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c --target=x86_64-linux-gnu -shared -fPIC -nostdlib -fuse-ld=lld %S/lib.c -o %t.d/lib.so
// RUN: %clang_c --target=arm64-apple-macos11 -dynamiclib -nostdlib -fuse-ld=lld %S/lib.c -o %t.d/lib.dylib
// RUN: %clang_c --target=x86_64-w64-windows-gnu -shared -nostdlib -fuse-ld=lld %S/lib.c -o %t.d/lib.dll
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/main.c -o %t.d/so.o
// RUN: %clang_c --target=arm64-apple-macos11 -ffreestanding -c %S/main.c -o %t.d/dylib.o
// RUN: %clang_c --target=x86_64-w64-windows-gnu -ffreestanding -c %S/main.c -o %t.d/dll.o
// RUN: { %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o %t.d/lib.so -o %t.d/so.exe 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.d/so.exe
// CHECK: error [L008E]: {{.*}}lib.so was compiled without that define
// RUN: echo '{ global: lib_make; local: *; };' > %t.d/own.ver
// RUN: %clang_c --target=x86_64-linux-gnu -shared -fPIC -nostdlib -fuse-ld=lld -Wl,--version-script=%t.d/own.ver %S/lib.c -o %t.d/own.so
// RUN: %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o %t.d/own.so -o %t.d/own.exe
// RUN: %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o --ld-flags=-Bdynamic --ld-flags=%t.d/own.so -o %t.d/own2.exe
// Of the files that are no input, only objects are read: not a file of data, or
// the program that loads a bundle.
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/lib.c -o %t.d/lib.o
// RUN: %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o --ld-flags=--format=binary --ld-flags=%t.d/lib.o --ld-flags=--format=default -o %t.d/data.exe
// RUN: %clang_c --target=arm64-apple-macos11 -ffreestanding -nostdlib -fuse-ld=lld %S/main.c %S/lib.c -o %t.d/loader
// RUN: %kairo --target=arm64-apple-macos11 -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/dylib.o --ld-flags=-bundle --ld-flags=-bundle_loader --ld-flags=%t.d/loader -o %t.d/x.bundle
// RUN: %kairo --target=arm64-apple-macos11 -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/dylib.o %t.d/lib.dylib -o %t.d/dylib.exe
// RUN: %kairo --target=x86_64-w64-windows-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/dll.o %t.d/lib.dll -o %t.d/dll.exe
// Two members of one name with the same wrong ABI number, one of which names
// oom_retry: the number is refused whichever the link takes.
// RUN: mkdir -p %t.d/a %t.d/b
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/member.c -DNUMBER=2 -DFACTS=1 -DRETRIES -DFN=one -o %t.d/a/u.o
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/member.c -DNUMBER=2 -DFACTS=1 -DFN=two -o %t.d/b/u.o
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/member.c -DNUMBER=1 -DFACTS=9 -DDEFINES -DFN=three -o %t.d/three.o
// RUN: %llvm-ar qcs %t.d/two.a %t.d/a/u.o %t.d/b/u.o
// RUN: { %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o %t.d/three.o %t.d/two.a --ld-flags=--undefined=one -o %t.d/twins.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TWINS
// RUN: test ! -e %t.d/twins.exe
// TWINS: error [L008E]: {{.*}}three.o was built for Kairo ABI 1, but {{.*}}two.a(u.o) for Kairo ABI 2
// An object with no Kairo record that names the runtime's oom_retry is refused:
// nothing says it was compiled with the define. A C function that only ends in
// the same name is not the runtime's.
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/member.c -DRETRIES -DFN=four -o %t.d/unrecorded.o
// RUN: { %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o %t.d/three.o %t.d/unrecorded.o -o %t.d/unrecorded.exe 2>&1 || true; } | %FileCheck %s --check-prefix=UNRECORDED
// RUN: test ! -e %t.d/unrecorded.exe
// UNRECORDED: error [L008E]: {{.*}}unrecorded.o uses oom_retry and has no Kairo ABI record
// RUN: %clang_c --target=x86_64-linux-gnu -ffreestanding -c %S/member.c -DFN=my_oom_retry -o %t.d/named.o
// RUN: %kairo --target=x86_64-linux-gnu -D__KAIRO_OOM_HANDLER_SET__ --no-crt --no-default-libs %t.d/so.o %t.d/named.o -o %t.d/named.exe
