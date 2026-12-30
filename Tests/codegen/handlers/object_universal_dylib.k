// A universal dylib can hold the Kairo runtime for one architecture and not for
// another: a link takes what the slice for its target says. Under a
// `@handler(signal)` the Kairo library comes ahead of a dylib whose slice
// defines the runtime object's symbol, and of no other.

@handler(signal)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The plan shows what the link would be given, and builds nothing.
// REQUIRES: clang, kcc, bundled-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int kairo_rt_signal(void) { return 1; }' > %t.d/rt.c
// RUN: echo 'int g(void) { return 1; }' > %t.d/g.c
// RUN: %clang_c --target=arm64-apple-macos11 -dynamiclib -nostdlib -fuse-ld=lld %t.d/rt.c -o %t.d/rt-arm.dylib
// RUN: %clang_c --target=x86_64-apple-macos11 -dynamiclib -nostdlib -fuse-ld=lld %t.d/rt.c -o %t.d/rt-x86.dylib
// RUN: %clang_c --target=arm64-apple-macos11 -dynamiclib -nostdlib -fuse-ld=lld %t.d/g.c -o %t.d/g-arm.dylib
// RUN: %clang_c --target=x86_64-apple-macos11 -dynamiclib -nostdlib -fuse-ld=lld %t.d/g.c -o %t.d/g-x86.dylib
// RUN: python3 %S/inputs/object_files.py universal %t.d/arm.dylib arm64:%t.d/rt-arm.dylib x86_64:%t.d/g-x86.dylib
// RUN: python3 %S/inputs/object_files.py universal %t.d/x86.dylib arm64:%t.d/g-arm.dylib x86_64:%t.d/rt-x86.dylib

// RUN: %if sysroot-arm64-macosx %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=arm64-apple-macos %s %t.d/arm.dylib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OWN %}
// RUN: %if sysroot-x86_64-macosx %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-apple-macos %s %t.d/x86.dylib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OWN %}
// OWN: -u _kairo_rt_signal {{.*}}object_universal_dylib.o --start-lib '<kairo-library>/*.o' --end-lib {{.*}}.dylib

// RUN: %if sysroot-arm64-macosx %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=arm64-apple-macos %s %t.d/x86.dylib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OTHER %}
// RUN: %if sysroot-x86_64-macosx %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-apple-macos %s %t.d/arm.dylib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OTHER %}
// OTHER: object_universal_dylib.o {{[^ ]*}}.dylib --start-lib '<kairo-library>/*.o' --end-lib
