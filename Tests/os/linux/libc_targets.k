// Type-checks os, the libc layer included, for every Linux target with a
// sysroot. The per-arch proofs build only the syscall layer and the libc tests
// run on the host, so a libc binding whose C type differs by word size (an
// unsigned long taken from usize) went unchecked on the 32-bit arches.
//
// RUN: %if host-linux %{ %kairo --type-check-only %s %}
// RUN: %if sysroot-i686-linux-musl %{ %kairo --type-check-only --target=i686-linux-musl %s %}
// RUN: %if sysroot-i686-linux-gnu %{ %kairo --type-check-only --target=i686-linux-gnu %s %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo --type-check-only --target=x86_64-linux-gnu %s %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo --type-check-only --target=aarch64-linux-musl %s %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ %kairo --type-check-only --target=aarch64_be-linux-musl %s %}
// RUN: %if sysroot-armv6-linux-musl %{ %kairo --type-check-only --target=armv6-linux-musl %s %}
// RUN: %if sysroot-armv7-linux-musl %{ %kairo --type-check-only --target=armv7-linux-musl %s %}
// RUN: %if sysroot-thumbv7-linux-musl %{ %kairo --type-check-only --target=thumbv7-linux-musl %s %}
// RUN: %if sysroot-riscv32-linux-musl %{ %kairo --type-check-only --target=riscv32-linux-musl %s %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kairo --type-check-only --target=riscv64-linux-musl %s %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kairo --type-check-only --target=loongarch64-linux-musl %s %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kairo --type-check-only --target=powerpc-linux-musl %s %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kairo --type-check-only --target=powerpc64-linux-musl %s %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kairo --type-check-only --target=powerpc64le-linux-musl %s %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo --type-check-only --target=s390x-linux-musl %s %}
// RUN: %if sysroot-mips-linux-musl %{ %kairo --type-check-only --target=mips-linux-musl %s %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kairo --type-check-only --target=mipsel-linux-musl %s %}
// RUN: %if sysroot-mips64-linux-musl %{ %kairo --type-check-only --target=mips64-linux-musl %s %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kairo --type-check-only --target=mips64el-linux-musl %s %}

eval if defined!(__linux__) {
    import os::linux::elf_misc as linux_elf_misc
    import os::linux::libc as linux_libc
}
fn main() -> i32 {
    if linux_libc::getauxval(linux_elf_misc::AT_PAGESZ) < 4096 {
        return 1
    }

    return 0
}
