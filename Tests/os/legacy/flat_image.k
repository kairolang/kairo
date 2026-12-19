// --image=flat writes a raw binary that starts at its first byte: a jump to
// main (rel16 for 16-bit code, rel32 otherwise), then code and data, with
// zero-initialized statics in the file as zeros. --image-base says where it
// is loaded; the default is 0x7E00 for 16-bit code and 1 MiB otherwise.

static counter: [u32; 4]
static answer: u32 = 0x4B41524F

fn main() -> i32 {
    counter[1] = answer
    return counter[1] as i32
}

// a bare no-OS build has no runtime to supply the crash path (SC392E)
@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// JMP: e9
// VALUE: 4f 52 41 4b

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.c16 %t.i686 %t.x64
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=flat -o %t.c16
// RUN: %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=flat -o %t.i686
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=flat --image-base 0x200000 -o %t.x64
// RUN: od -An -tx1 -N1 %t.c16 | %FileCheck %s --check-prefix=JMP
// RUN: od -An -tx1 -N1 %t.i686 | %FileCheck %s --check-prefix=JMP
// RUN: od -An -tx1 -N1 %t.x64 | %FileCheck %s --check-prefix=JMP
// RUN: od -An -v -tx1 %t.c16 | %FileCheck %s --check-prefix=VALUE
// RUN: od -An -v -tx1 %t.i686 | %FileCheck %s --check-prefix=VALUE
// RUN: od -An -v -tx1 %t.x64 | %FileCheck %s --check-prefix=VALUE
