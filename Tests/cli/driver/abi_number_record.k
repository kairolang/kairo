// Every object compiled from a .k holds one ABI number record, whatever its
// format and whatever the flags: kld takes an object that shows itself to be
// Kairo's and has no number for one an older compiler built. The object
// cache's record names the same number, for an object that lost the section.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// The object cache is on here (lit turns it off) for its record.
// Beside the number an object says which heap its code calls: the default one,
// or the one its own file sets. Compiled with --global-allocator-set, a file
// that sets none says neither, and has its number all the same. Beside the
// number are the facts: a .k's object (1) with an allocator record (4), and, with
// no builtins, none that calls oom_retry (8).
// RUN: %if sysroot-x86_64-linux-musl %{ env KAIRO_NO_CACHE=0 %kairo %s -c --target=x86_64-linux-musl -o %t.d/elf.o --cache-dir %t.d/c1 %}
// RUN: %if sysroot-x86_64-linux-musl %{ python3 %S/inputs/abi_records.py %t.d/elf.o | %FileCheck %s --check-prefix=ELF %}
// ELF: elf.o: allocator records 1, number records 1 [[N:\[[1-9][0-9]*\]]], facts [5], cache records [[N]]
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s -c --target=x86_64-linux-musl -O3 -g --global-allocator-set --no-cache -o %t.d/set.o %}
// RUN: %if sysroot-x86_64-linux-musl %{ python3 %S/inputs/abi_records.py %t.d/set.o | %FileCheck %s --check-prefix=SET %}
// SET: set.o: allocator records 0, number records 1 [{{[1-9][0-9]*}}], facts [1], cache records []
// RUN: %kairo %s -c --target=x86_64-linux-gnu --no-builtins --no-oslib --no-syslib --no-stdlib --no-cache -o %t.d/bare.o
// RUN: python3 %S/inputs/abi_records.py %t.d/bare.o | %FileCheck %s --check-prefix=BARE
// BARE: bare.o: allocator records 1, number records 1 [{{[1-9][0-9]*}}], facts [13], cache records []
// RUN: %if sysroot-x86_64-windows-gnu %{ env KAIRO_NO_CACHE=0 %kairo %s -c --target=x86_64-windows-gnu -o %t.d/coff.o --cache-dir %t.d/c2 %}
// RUN: %if sysroot-x86_64-windows-gnu %{ python3 %S/inputs/abi_records.py %t.d/coff.o | %FileCheck %s --check-prefix=COFF %}
// COFF: coff.o: allocator records 1, number records 1 [[N:\[[1-9][0-9]*\]]], facts [5], cache records [[N]]
// RUN: %if sysroot-arm64-macosx %{ env KAIRO_NO_CACHE=0 %kairo %s -c --target=arm64-apple-macosx11.0 -o %t.d/macho.o --cache-dir %t.d/c3 %}
// RUN: %if sysroot-arm64-macosx %{ python3 %S/inputs/abi_records.py %t.d/macho.o | %FileCheck %s --check-prefix=MACHO %}
// MACHO: macho.o: allocator records 1, number records 1 [[N:\[[1-9][0-9]*\]]], facts [5], cache records [[N]]
// The cache writes no record for wasm.
// RUN: %if sysroot-wasm32-wasi %{ env KAIRO_NO_CACHE=0 %kairo %s -c --target=wasm32-wasi -o %t.d/wasm.o --cache-dir %t.d/c4 %}
// RUN: %if sysroot-wasm32-wasi %{ python3 %S/inputs/abi_records.py %t.d/wasm.o | %FileCheck %s --check-prefix=WASM %}
// WASM: wasm.o: allocator records 1, number records 1 [{{[1-9][0-9]*}}], facts [5], cache records []
// A shared library keeps the record of each object in it, also where the link
// drops what nothing refers to, as -O2 does.
// RUN: %if sysroot-x86_64-linux-gnu %{ printf 'pub fn one() -> i32 { return 1 }\n' > %t.d/lib.k %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %t.d/lib.k --shared --target=x86_64-linux-gnu -O2 -o %t.d/lib.so --cache-dir %t.d/c6 %}
// RUN: %if sysroot-x86_64-linux-gnu %{ python3 %S/inputs/abi_records.py %t.d/lib.so | %FileCheck %s --check-prefix=SO %}
// SO: lib.so: {{.*}} number records {{[1-9][0-9]*}} [
// Bitcode has it as a global.
// RUN: %kairo %s -c --emit llvm-ir -o %t.d/m.ll --cache-dir %t.d/c5
// RUN: %FileCheck %s --check-prefix=IR --input-file=%t.d/m.ll --implicit-check-not='x i8] c"\7FKABI\03'
// IR: @{{.*}}__kairo_abi_number{{.*}} = internal constant [8 x i8] c"\7FKABI\03\{{[0-9A-F][0-9A-F]}}\05"
