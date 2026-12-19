// A runtime array links on every tier, with one definition of its stack
// limit, rt/stack_limit.c's, which the link takes only because the program
// uses one: a machine with no OS (the os layer), --freestanding with the
// library, with the os layer alone and with neither, the bare flags, and
// UEFI. Where no library supplies the global allocator's C ABI and memset,
// the program brings them (runtime_stack_rt_alloc.c). Linked, not run. Where
// the slot is thread-local across two formats with their own TLS (Mach-O, MinGW), the program object
// reaches it through that format's TLS relocation and rt/stack_limit.c's
// object defines it in the TLS section: checked on the objects of a -c run,
// whose runtime goes to the cache directory. A bare -c object linked in a
// second run, which has no Kairo source, still takes the file.

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn work(n: usize) -> i32 {
    var a: [u8; n]
    a[n - 1] = 3
    return a[n - 1] as i32 + a[0] as i32
}

fn main() -> i32 {
    return work(len_of(16))
}

// with no os layer nothing else ends a crash
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// ELF-DAG: {{[WT]}} __kairo_rta_bytes
// ELF-DAG: {{[DdBbVv]}} __kairo_stack_low
// ELF-DAG: {{[WT]}} __kairo_stack_query
// ELF-DAG: T __kairo_stack_slow

// UEFI: -start-lib {{.*}}/kairo/stack_limit.o{{.*}} -end-lib

// MACHO-K: ARM64_RELOC_TLVP_LOAD_PAGE21 ___kairo_stack_low
// MACHO-C: __DATA,__thread_vars ___kairo_stack_low

// MINGW-K: IMAGE_REL_AMD64_SECREL __kairo_stack_low
// MINGW-C: .tls$
// MINGW-SYM: D __kairo_stack_low

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=x86_64-unknown-none-elf -o %t.d/metal.elf
// RUN: %nm %t.d/metal.elf | %FileCheck %s --check-prefix=ELF --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding -o %t.d/free.elf
// RUN: %nm %t.d/free.elf | %FileCheck %s --check-prefix=ELF --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s %S/runtime_stack_rt_alloc.c --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/free_os.elf
// RUN: %nm %t.d/free_os.elf | %FileCheck %s --check-prefix=ELF --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s %S/runtime_stack_rt_alloc.c --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/free_bare.elf
// RUN: %nm %t.d/free_bare.elf | %FileCheck %s --check-prefix=ELF --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s %S/runtime_stack_rt_alloc.c --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/bare.elf
// RUN: %nm %t.d/bare.elf | %FileCheck %s --check-prefix=ELF --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib -fno-exceptions -c -o %t.d/bare2.o
// RUN: %kairo %t.d/bare2.o %S/runtime_stack_rt_alloc.c --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/bare2.elf
// RUN: %nm %t.d/bare2.elf | %FileCheck %s --check-prefix=ELF --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %if sysroot-x86_64-uefi %{ %kairo %s --target=x86_64-unknown-uefi --print-ld-args -o %t.d/a.efi | %FileCheck %s --check-prefix=UEFI %}
// RUN: %if sysroot-x86_64-uefi %{ %kairo %s --target=x86_64-unknown-uefi -o %t.d/a.efi %}
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx -c -o %t.d/mac.o --cache-dir %t.d/cm %}
// RUN: %if sysroot-arm64-macosx %{ %objdump -r %t.d/mac.o | %FileCheck %s --check-prefix=MACHO-K %}
// RUN: %if sysroot-arm64-macosx %{ %objdump -t %t.d/cm/kairo/stack_limit.o | %FileCheck %s --check-prefix=MACHO-C %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-windows-gnu -c -o %t.d/mingw.o --cache-dir %t.d/cw %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %objdump -r %t.d/mingw.o | %FileCheck %s --check-prefix=MINGW-K %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %objdump -h %t.d/cw/kairo/stack_limit.o | %FileCheck %s --check-prefix=MINGW-C %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %nm %t.d/cw/kairo/stack_limit.o | %FileCheck %s --check-prefix=MINGW-SYM %}
