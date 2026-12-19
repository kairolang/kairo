// --image=boot-sector writes a 512-byte flat binary linked at 0x7C00: start
// code first (it begins with cli), the program after it, 0x55 0xAA in the
// last two bytes. A program that needs more than 510 bytes is a link error,
// and so is a target whose code is not 16-bit.

fn main() -> i32 {
    return 0
}

// a bare no-OS build has no runtime to supply the crash path (SC392E)
@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// SIZE: 512
// START: fa ea 06 7c 00 00
// SIG: 55 aa
// BIG: error [L002E]: the boot sector's code and data do not fit in 510 bytes
// MODE: error [L002E]: --image=boot-sector needs 16-bit code
// BASE: error [L002E]: --image-base applies to --image=flat
// SCRIPT: error [L002E]: --image generates the linker script; it cannot be combined with --linker-script
// KIND: error [L002E]: unknown --image 'floppy'; expected flat, boot-sector or multiboot2
// HOSTED: error [L002E]: --image=flat is for x86 targets with no OS

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.img %t.big
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=boot-sector -o %t.img
// RUN: wc -c < %t.img | %FileCheck %s --check-prefix=SIZE
// RUN: od -An -tx1 -N6 %t.img | %FileCheck %s --check-prefix=START
// RUN: od -An -tx1 -j510 -N2 %t.img | %FileCheck %s --check-prefix=SIG
// RUN: { %kairo %S/e820_run.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=BIG
// RUN: test ! -e %t.big
// RUN: { %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=boot-sector -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=MODE
// RUN: { %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=boot-sector --image-base 0x8000 -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=BASE
// RUN: { %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=boot-sector --linker-script %s -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=SCRIPT
// RUN: { %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=floppy -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=KIND
// RUN: %if sysroot-x86_64-linux-musl %{ { %kairo %s --target=x86_64-linux-musl --image=flat -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=HOSTED %}
