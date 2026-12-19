// The bare flags (--no-builtins --no-oslib --no-syslib --no-stdlib --no-crt
// --no-default-libs) compile no runtime, even with every library root named
// on the command line (lit's %kairo names them): with neither the builtin
// library nor the os layer in the build nothing calls into one. A boot
// sector then fits in 512 bytes. An x86_64 Multiboot image keeps the os
// layer's 32-bit entry code, which its linker script names.

fn main() -> i32 {
    return 0
}

ffi "c" fn kmain(magic: u32, info: u32) {
    while true { }
}

// with no runtime nothing else ends a crash on a machine with no OS
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// LD: -e main
// LD-NOT: /kairo/{{[a-z0-9_]+}}.o

// VERBOSE-NOT: runtime compile words

// SIZE: 512

// MB64: /kairo/multiboot64.o
// MB64-NOT: /kairo/{{[a-z0-9_]+}}.o

// LINUX: -e _start
// LINUX-NOT: /kairo/{{[a-z0-9_]+}}.o

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.img
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --print-ld-args -o %t.x64 | %FileCheck %s --check-prefix=LD
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -v -o %t.x64 2>&1 | %FileCheck %s --check-prefix=VERBOSE
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=boot-sector -o %t.img
// RUN: wc -c < %t.img | %FileCheck %s --check-prefix=SIZE
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain --print-ld-args -o %t.mb | %FileCheck %s --check-prefix=MB64
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --entry=_start --print-ld-args -o %t.lx | %FileCheck %s --check-prefix=LINUX %}
