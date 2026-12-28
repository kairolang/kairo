// A Mach-O library that re-exports one with a Kairo runtime answers for it: the
// Kairo library comes ahead of it, as it does ahead of the other. When it is a
// raw linker word, or the re-exported library is not found, the object that
// installs the fault handlers is an object of the link, asked for by no name. A
// system library holds no runtime.

@handler(signal)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The plan shows what the link would be given, and builds nothing.
// REQUIRES: kcc, bundled-sysroot, sysroot-arm64-macosx
// RUN: rm -rf %t.d && mkdir -p %t.d/k %t.d/re
// DEFINE: %{dylib} = %kcc --target=arm64-apple-macos -shared -nostdlib
// DEFINE: %{plan} = env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=arm64-apple-macos %s -o %t.d/x
// DEFINE: %{ahead} = %FileCheck %s --check-prefix=AHEAD
// DEFINE: %{object} = %FileCheck %s --check-prefix=OBJECT --implicit-check-not=_kairo_rt_signal
// RUN: printf 'int kairo_rt_signal(void) { return 1; }\n' > %t.d/f.c && printf 'int g(void) { return 1; }\n' > %t.d/g.c
// RUN: %{dylib} %t.d/f.c -Wl,-install_name,@rpath/libk.dylib -o %t.d/k/libk.dylib
// RUN: %{dylib} %t.d/g.c -Wl,-reexport_library,%t.d/k/libk.dylib -Wl,-rpath,@loader_path/../k -o %t.d/re/libre.dylib
// RUN: %{plan} %t.d/re/libre.dylib 2>&1 | %{ahead}
// AHEAD: -u _kairo_rt_signal {{.*}}object_reexport_library.o --start-lib '<kairo-library>/*.o' --end-lib {{[^ ]*(libre\.dylib|stub\.tbd)}}
// RUN: %{plan} -Wl,%t.d/re/libre.dylib 2>&1 | %{object}
// OBJECT: '<kairo-library>/crash.o' {{.*}}object_reexport_library.o {{.*}}--start-lib

// RUN: printf '%%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-macos ]' "install-name: '/x/libstub.dylib'" 'reexported-libraries:' '  - targets: [ arm64-macos ]' "    libraries: [ '@rpath/libk.dylib' ]" '...' > %t.d/stub.tbd
// RUN: %{plan} -L%t.d/k %t.d/stub.tbd 2>&1 | %{ahead}
// RUN: %{plan} %t.d/stub.tbd 2>&1 | %{object}

// RUN: printf '%%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-macos ]' "install-name: '/x/libsys.dylib'" 'reexported-libraries:' '  - targets: [ arm64-macos ]' "    libraries: [ '/usr/lib/libz.1.dylib', '/usr/lib/libnone.dylib' ]" '...' > %t.d/sys.tbd
// RUN: %{plan} %t.d/sys.tbd 2>&1 | %FileCheck %s --check-prefix=SYSTEM
// SYSTEM: -u _kairo_rt_signal {{.*}}object_reexport_library.o {{[^ ]*}}sys.tbd --start-lib '<kairo-library>/*.o' --end-lib
