// Every constant os::linux re-exports has the value clang gives the
// same macro, converted to the constant's C type, on each Linux target:
// the oracle captures every macro, then static_asserts Kairo's emitted
// value against it. A target lit has no sysroot for is skipped.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family linux --target x86_64-linux-gnu --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family linux --target x86_64-linux-musl --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family linux --target aarch64-linux-gnu --tmp %t --kairo %kairo_bin
// RUN: python3 %S/../../../Scripts/os_gen.py oracle --family linux --target aarch64-linux-musl --tmp %t --kairo %kairo_bin
// RUN: %if sysroot-i686-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target i686-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-i686-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target i686-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-aarch64_be-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target aarch64_be-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target aarch64_be-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-armv6-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target armv6-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-armv7-linux-gnueabihf %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target armv7-linux-gnueabihf --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-armv7-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target armv7-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-thumbv7-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target thumbv7-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-riscv64-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target riscv64-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-riscv64-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target riscv64-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-riscv32-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target riscv32-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-riscv32-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target riscv32-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-powerpc-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target powerpc-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-powerpc-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target powerpc-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-powerpc64-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target powerpc64-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-powerpc64-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target powerpc64-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-powerpc64le-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target powerpc64le-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target powerpc64le-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-s390x-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target s390x-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-s390x-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target s390x-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mips-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mips-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mips-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mips-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mipsel-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mipsel-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mipsel-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mipsel-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mips64-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mips64-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mips64-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mips64-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mips64el-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mips64el-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-mips64el-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target mips64el-linux-musl --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-loongarch64-linux-gnu %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target loongarch64-linux-gnu --tmp %t --kairo %kairo_bin %}
// RUN: %if sysroot-loongarch64-linux-musl %{ python3 %S/../../../Scripts/os_gen.py oracle --family linux --target loongarch64-linux-musl --tmp %t --kairo %kairo_bin %}
