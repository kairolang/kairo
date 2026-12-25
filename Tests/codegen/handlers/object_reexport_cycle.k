// A Mach-O library that re-exports itself, or one that re-exports it in turn, is
// read once, and the Kairo runtime of either counts for both.

@handler(signal)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The plan shows what the link would be given, and builds nothing. A driver
// that follows the re-exports round and round runs out of stack or of time.
// REQUIRES: kcc, bundled-sysroot, sysroot-arm64-macosx
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{plan} = env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache timeout 120 %kcc -### --target=arm64-apple-macos %s -L%t.d -o %t.d/x
// RUN: printf '%%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-macos ]' "install-name: '/x/libself.dylib'" 'reexported-libraries:' '  - targets: [ arm64-macos ]' "    libraries: [ '/x/libself.dylib' ]" 'exports:' '  - targets: [ arm64-macos ]' '    symbols: [ _kairo_rt_signal ]' '...' > %t.d/libself.tbd
// RUN: %{plan} %t.d/libself.tbd 2>&1 | %FileCheck %s
// CHECK: -u _kairo_rt_signal {{.*}}object_reexport_cycle.o --start-lib '<kairo-library>/*.o' --end-lib {{[^ ]*lib(self|one)\.tbd}}

// RUN: printf '%%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-macos ]' "install-name: '/x/libone.dylib'" 'reexported-libraries:' '  - targets: [ arm64-macos ]' "    libraries: [ '/x/libtwo.dylib' ]" '...' > %t.d/libone.tbd
// RUN: printf '%%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-macos ]' "install-name: '/x/libtwo.dylib'" 'reexported-libraries:' '  - targets: [ arm64-macos ]' "    libraries: [ '/x/libone.dylib' ]" 'exports:' '  - targets: [ arm64-macos ]' '    symbols: [ _kairo_rt_signal ]' '...' > %t.d/libtwo.tbd
// RUN: %{plan} %t.d/libone.tbd 2>&1 | %FileCheck %s
