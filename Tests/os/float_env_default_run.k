// os_float_env_default (Lib/os/include/float_env.h, what the start code of a
// target with no OS runs before main) takes the float unit from a poisoned
// state (flush to zero, round toward zero, a 53-bit x87 control word) back
// to IEEE's default: MXCSR 0x1F80 and x87 0x037F on x86, FPCR 0 on aarch64,
// fcsr 0 on riscv64, FCSR0 0 on loongarch64. Run here as Linux programs,
// natively or under qemu-user, since the instructions are the same ones.
// (inputs/float_env_poison.c)

ffi "c" fn float_env_poisoned() -> usize

fn main() -> i32 {
    var left = float_env_poisoned()
    if left != 0 {
        crash!(f"float env left at {left}")
    }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s %S/inputs/float_env_poison.c --target=x86_64-linux-musl -o %t.d/x64 --cache-dir %t.d/c1
// RUN: %t.d/x64
// RUN: %if sysroot-i686-linux-musl && run-i686-linux-musl %{ %kairo %s %S/inputs/float_env_poison.c --target=i686-linux-musl -o %t.d/i686 --cache-dir %t.d/c2 %}
// RUN: %if sysroot-i686-linux-musl && run-i686-linux-musl %{ %t.d/i686 %}
// RUN: %if sysroot-aarch64-linux-musl && run-aarch64-linux-musl %{ %kairo %s %S/inputs/float_env_poison.c --target=aarch64-linux-musl -o %t.d/a64 --cache-dir %t.d/c3 %}
// RUN: %if sysroot-aarch64-linux-musl && run-aarch64-linux-musl %{ %t.d/a64 %}
// RUN: %if sysroot-riscv64-linux-musl && run-riscv64-linux-musl %{ %kairo %s %S/inputs/float_env_poison.c --target=riscv64-linux-musl -o %t.d/rv64 --cache-dir %t.d/c4 %}
// RUN: %if sysroot-riscv64-linux-musl && run-riscv64-linux-musl %{ %t.d/rv64 %}
// RUN: %if sysroot-loongarch64-linux-musl && run-loongarch64-linux-musl %{ %kairo %s %S/inputs/float_env_poison.c --target=loongarch64-linux-musl -o %t.d/la64 --cache-dir %t.d/c5 %}
// RUN: %if sysroot-loongarch64-linux-musl && run-loongarch64-linux-musl %{ %t.d/la64 %}
