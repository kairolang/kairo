// A link with a `@handler(signal)` asks its linker for the runtime object that
// installs the fault handlers, by a symbol spelled as the target's objects
// spell it. The Kairo library comes ahead of a shared library that defines the
// same symbol, whose own runtime would answer first, and of no other.

@handler(signal)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    while true { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The plan shows what the link would be given, and builds nothing: no Kairo
// library for any of the targets.
// REQUIRES: kcc, clang, bundled-sysroot, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '#ifdef _WIN32\n__declspec(dllexport)\n#endif\nint kairo_rt_signal(void) { return 1; }\n' > %t.d/f.c
// RUN: printf 'int kairo_rt_signal(void);\nconst char *name = "kairo_rt_signal";\nint g(void) { return kairo_rt_signal(); }\n' > %t.d/use.c
// RUN: printf '#ifdef _WIN32\n__declspec(dllexport)\n#endif\nint g(void) { return 1; }\n' > %t.d/g.c

// RUN: %if sysroot-x86_64-linux-gnu %{ %kcc --target=x86_64-linux-gnu -shared -nostdlib %t.d/f.c -o %t.d/elf.so && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %s %t.d/elf.so -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=ELF %}
// ELF: --undefined=kairo_rt_signal {{.*}}object_fault_symbol.o --start-lib '<kairo-library>/*.o' --end-lib {{.*}}elf.so

// A library that only uses the symbol, or holds its name in a string, has no
// runtime. clang links it: kcc would link the runtime file that has the symbol.
// RUN: %if sysroot-x86_64-linux-gnu %{ %clang_c --target=x86_64-linux-gnu -shared -nostdlib -fuse-ld=lld %t.d/use.c -o %t.d/use.so && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %s %t.d/use.so -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=ELFUSE %}
// ELFUSE: object_fault_symbol.o {{[^ ]*}}use.so --start-lib '<kairo-library>/*.o' --end-lib
// RUN: %if sysroot-arm64-macosx %{ %clang_c --target=arm64-apple-macos -shared -nostdlib -fuse-ld=lld -Wl,-undefined,dynamic_lookup %t.d/use.c -o %t.d/use.dylib && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=arm64-apple-macos %s %t.d/use.dylib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=MACHOUSE %}
// MACHOUSE: object_fault_symbol.o {{[^ ]*}}use.dylib --start-lib '<kairo-library>/*.o' --end-lib

// RUN: %if sysroot-arm64-macosx %{ %kcc --target=arm64-apple-macos -shared -nostdlib %t.d/f.c -o %t.d/macho.dylib && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=arm64-apple-macos %s %t.d/macho.dylib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=MACHO %}
// MACHO: -u _kairo_rt_signal {{.*}}object_fault_symbol.o --start-lib '<kairo-library>/*.o' --end-lib {{.*}}macho.dylib
// RUN: printf '%%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-macos ]' "install-name: '/usr/lib/libstub.dylib'" 'exports:' '  - targets: [ arm64-macos ]' '    symbols: [ _kairo_rt_signal ]' '...' > %t.d/stub.tbd
// RUN: %if sysroot-arm64-macosx %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=arm64-apple-macos %s %t.d/stub.tbd -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=TBD %}
// TBD: object_fault_symbol.o --start-lib '<kairo-library>/*.o' --end-lib {{.*}}stub.tbd

// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc -shared -nostdlib %t.d/f.c -Xkairo --no-entry -Wl,-implib:%t.d/coff.lib -o %t.d/coff.dll && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-pc-windows-msvc %s %t.d/coff.lib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=COFF %}
// COFF: -include:kairo_rt_signal {{.*}}object_fault_symbol.o -start-lib '<kairo-library>/*.o' -end-lib {{.*}}coff.lib
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc -shared -nostdlib %t.d/g.c -Xkairo --no-entry -Wl,-implib:%t.d/plain.lib -o %t.d/plain.dll && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-pc-windows-msvc %s %t.d/plain.lib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=COFFPLAIN %}
// COFFPLAIN: object_fault_symbol.o {{[^ ]*}}plain.lib -start-lib '<kairo-library>/*.o' -end-lib

// The search for an import library ends at a member whose size, or name, runs
// past the end of the file: the linker reports it.
// RUN: %if sysroot-x86_64-windows-msvc %{ %kcc --target=x86_64-pc-windows-msvc -c %t.d/f.c -o %t.d/f.obj && %llvm-ar rcs %t.d/cut.lib %t.d/f.obj %}
// RUN: printf '#1/9000000000   0           0     0     644     9999999999`\n' >> %t.d/cut.lib
// RUN: %if sysroot-x86_64-windows-msvc %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-pc-windows-msvc %s %t.d/cut.lib -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=CUT %}
// CUT: object_fault_symbol.o {{.*}}cut.lib -start-lib '<kairo-library>/*.o' -end-lib

// RUN: %if sysroot-x86_64-windows-gnu %{ %kcc --target=x86_64-w64-windows-gnu -shared -nostdlib %t.d/f.c -Xkairo --no-entry -Wl,--out-implib=%t.d/mingw.dll.a -o %t.d/mingw.dll && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-w64-windows-gnu %s %t.d/mingw.dll.a -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=MINGW %}
// MINGW: --undefined=kairo_rt_signal {{.*}}object_fault_symbol.o '<kairo-library>/libkairo.a' {{.*}}mingw.dll.a

// 32-bit x86 puts an underscore before a C name.
// RUN: %if sysroot-i686-windows-gnu %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=i686-w64-windows-gnu %s -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=MINGW32 %}
// MINGW32: --undefined=_kairo_rt_signal

// WASI delivers no signals, and rt/crash.c installs nothing there.
// RUN: %if sysroot-wasm32-wasi %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=wasm32-wasi %s -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=WASM --implicit-check-not=kairo_rt_signal %}
// WASM: {{wasm-ld .*}}<kairo-library>

// A handler in an object counts as one in a source does, and without one the
// link does not ask.
// RUN: printf 'fn main() -> i32 {\n    return 0\n}\n' > %t.d/plain.k
// RUN: %if sysroot-x86_64-linux-gnu %{ %kcc --target=x86_64-linux-gnu -c %s -o %t.d/signal.o && env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %t.d/signal.o -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=OBJECT %}
// OBJECT: --undefined=kairo_rt_signal {{.*}}signal.o
// RUN: %if sysroot-x86_64-linux-gnu %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kcc -### --target=x86_64-linux-gnu %t.d/plain.k -o %t.d/x 2>&1 | %FileCheck %s --check-prefix=PLAIN --implicit-check-not=kairo_rt_signal %}
// PLAIN: plain.o {{.*}}<kairo-library>

// With no cache there is no library and so no object to ask for: ld64.lld and
// lld-link would refuse the name.
// RUN: %if sysroot-arm64-macosx %{ %kcc --target=arm64-apple-macos -c %s -o %t.d/macho.o && env KAIRO_NO_CACHE=1 %kairo --target arm64-apple-macos %t.d/macho.o --kairo-lib --print-ld-args -o %t.d/x | %FileCheck %s --check-prefix=NOCACHE --implicit-check-not=kairo_rt_signal %}
// NOCACHE: macho.o
