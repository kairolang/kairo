// The unreal-mode routine of a 16-bit flat image (__kairo_unreal) masks NMI
// across its round trip through protected mode: port 70h with bit 7 set
// (mov al, 8Dh; out 70h, al) before CR0.PE goes on, and CMOS register 0Dh
// selected again (mov al, 0Dh; out 70h, al) after it goes off. An NMI taken
// with PE set would index the real-mode IVT as an IDT. QEMU does not model
// the mask for an NMI it injects (the monitor's nmi command takes it
// whatever port 70h says), so no run can tell, and the test reads the
// routine's bytes: pushf, cli, push eax, push ds/es/fs/gs/ss, the mask,
// lgdt, PE on, the segment loads, PE off, the unmask, the pops and the
// return.

// ROUTINE: 9cfa66501e060fa00fa816b08de6700f0116{{[0-9a-f][0-9a-f][0-9a-f][0-9a-f]}}0f20c00c010f22c0eb00b808008ed88ec08ee08ee88ed00f20c024fe0f22c0eb00b00de670170fa90fa1071f66589dc3

fn main() -> i32 {
    return 0
}

// a bare no-OS build has no runtime to supply the crash path (SC392E)
@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.flat
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=flat -o %t.flat
// RUN: od -An -v -tx1 %t.flat | tr -d ' \n' | %FileCheck %s --check-prefix=ROUTINE
