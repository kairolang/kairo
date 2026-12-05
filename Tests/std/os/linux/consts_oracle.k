// Every constant std::os::linux re-exports has the value clang gives the
// same macro, converted to the constant's C type, on each Linux target:
// the oracle captures every macro, then static_asserts Kairo's emitted
// value against it. A target lit has no sysroot for is skipped.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/linux/consts.k -o %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target x86_64-linux-gnu --emit-headers %t/x86_64-linux-gnu
// RUN: %kcc --target=x86_64-linux-gnu -std=c++20 -fsyntax-only -I %t/x86_64-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target x86_64-linux-musl --emit-headers %t/x86_64-linux-musl
// RUN: %kcc --target=x86_64-linux-musl -std=c++20 -fsyntax-only -I %t/x86_64-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target aarch64-linux-gnu --emit-headers %t/aarch64-linux-gnu
// RUN: %kcc --target=aarch64-linux-gnu -std=c++20 -fsyntax-only -I %t/aarch64-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target aarch64-linux-musl --emit-headers %t/aarch64-linux-musl
// RUN: %kcc --target=aarch64-linux-musl -std=c++20 -fsyntax-only -I %t/aarch64-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp
// RUN: %if sysroot-i686-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target i686-linux-gnu --emit-headers %t/i686-linux-gnu %}
// RUN: %if sysroot-i686-linux-gnu %{ %kcc --target=i686-linux-gnu -std=c++20 -fsyntax-only -I %t/i686-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-i686-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target i686-linux-musl --emit-headers %t/i686-linux-musl %}
// RUN: %if sysroot-i686-linux-musl %{ %kcc --target=i686-linux-musl -std=c++20 -fsyntax-only -I %t/i686-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-aarch64_be-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target aarch64_be-linux-gnu --emit-headers %t/aarch64_be-linux-gnu %}
// RUN: %if sysroot-aarch64_be-linux-gnu %{ %kcc --target=aarch64_be-linux-gnu -std=c++20 -fsyntax-only -I %t/aarch64_be-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target aarch64_be-linux-musl --emit-headers %t/aarch64_be-linux-musl %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ %kcc --target=aarch64_be-linux-musl -std=c++20 -fsyntax-only -I %t/aarch64_be-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-armv6-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target armv6-linux-musl --emit-headers %t/armv6-linux-musl %}
// RUN: %if sysroot-armv6-linux-musl %{ %kcc --target=armv6-linux-musl -std=c++20 -fsyntax-only -I %t/armv6-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-armv7-linux-gnueabihf %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target armv7-linux-gnueabihf --emit-headers %t/armv7-linux-gnueabihf %}
// RUN: %if sysroot-armv7-linux-gnueabihf %{ %kcc --target=armv7-linux-gnueabihf -std=c++20 -fsyntax-only -I %t/armv7-linux-gnueabihf -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-armv7-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target armv7-linux-musl --emit-headers %t/armv7-linux-musl %}
// RUN: %if sysroot-armv7-linux-musl %{ %kcc --target=armv7-linux-musl -std=c++20 -fsyntax-only -I %t/armv7-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-thumbv7-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target thumbv7-linux-musl --emit-headers %t/thumbv7-linux-musl %}
// RUN: %if sysroot-thumbv7-linux-musl %{ %kcc --target=thumbv7-linux-musl -std=c++20 -fsyntax-only -I %t/thumbv7-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-riscv64-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target riscv64-linux-gnu --emit-headers %t/riscv64-linux-gnu %}
// RUN: %if sysroot-riscv64-linux-gnu %{ %kcc --target=riscv64-linux-gnu -std=c++20 -fsyntax-only -I %t/riscv64-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target riscv64-linux-musl --emit-headers %t/riscv64-linux-musl %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kcc --target=riscv64-linux-musl -std=c++20 -fsyntax-only -I %t/riscv64-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-riscv32-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target riscv32-linux-gnu --emit-headers %t/riscv32-linux-gnu %}
// RUN: %if sysroot-riscv32-linux-gnu %{ %kcc --target=riscv32-linux-gnu -std=c++20 -fsyntax-only -I %t/riscv32-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-riscv32-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target riscv32-linux-musl --emit-headers %t/riscv32-linux-musl %}
// RUN: %if sysroot-riscv32-linux-musl %{ %kcc --target=riscv32-linux-musl -std=c++20 -fsyntax-only -I %t/riscv32-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-powerpc-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target powerpc-linux-gnu --emit-headers %t/powerpc-linux-gnu %}
// RUN: %if sysroot-powerpc-linux-gnu %{ %kcc --target=powerpc-linux-gnu -std=c++20 -fsyntax-only -I %t/powerpc-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target powerpc-linux-musl --emit-headers %t/powerpc-linux-musl %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kcc --target=powerpc-linux-musl -std=c++20 -fsyntax-only -I %t/powerpc-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-powerpc64-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target powerpc64-linux-gnu --emit-headers %t/powerpc64-linux-gnu %}
// RUN: %if sysroot-powerpc64-linux-gnu %{ %kcc --target=powerpc64-linux-gnu -std=c++20 -fsyntax-only -I %t/powerpc64-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target powerpc64-linux-musl --emit-headers %t/powerpc64-linux-musl %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kcc --target=powerpc64-linux-musl -std=c++20 -fsyntax-only -I %t/powerpc64-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-powerpc64le-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target powerpc64le-linux-gnu --emit-headers %t/powerpc64le-linux-gnu %}
// RUN: %if sysroot-powerpc64le-linux-gnu %{ %kcc --target=powerpc64le-linux-gnu -std=c++20 -fsyntax-only -I %t/powerpc64le-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target powerpc64le-linux-musl --emit-headers %t/powerpc64le-linux-musl %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kcc --target=powerpc64le-linux-musl -std=c++20 -fsyntax-only -I %t/powerpc64le-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-s390x-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target s390x-linux-gnu --emit-headers %t/s390x-linux-gnu %}
// RUN: %if sysroot-s390x-linux-gnu %{ %kcc --target=s390x-linux-gnu -std=c++20 -fsyntax-only -I %t/s390x-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target s390x-linux-musl --emit-headers %t/s390x-linux-musl %}
// RUN: %if sysroot-s390x-linux-musl %{ %kcc --target=s390x-linux-musl -std=c++20 -fsyntax-only -I %t/s390x-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mips-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mips-linux-gnu --emit-headers %t/mips-linux-gnu %}
// RUN: %if sysroot-mips-linux-gnu %{ %kcc --target=mips-linux-gnu -std=c++20 -fsyntax-only -I %t/mips-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mips-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mips-linux-musl --emit-headers %t/mips-linux-musl %}
// RUN: %if sysroot-mips-linux-musl %{ %kcc --target=mips-linux-musl -std=c++20 -fsyntax-only -I %t/mips-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mipsel-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mipsel-linux-gnu --emit-headers %t/mipsel-linux-gnu %}
// RUN: %if sysroot-mipsel-linux-gnu %{ %kcc --target=mipsel-linux-gnu -std=c++20 -fsyntax-only -I %t/mipsel-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mipsel-linux-musl --emit-headers %t/mipsel-linux-musl %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kcc --target=mipsel-linux-musl -std=c++20 -fsyntax-only -I %t/mipsel-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mips64-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mips64-linux-gnu --emit-headers %t/mips64-linux-gnu %}
// RUN: %if sysroot-mips64-linux-gnu %{ %kcc --target=mips64-linux-gnu -std=c++20 -fsyntax-only -I %t/mips64-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mips64-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mips64-linux-musl --emit-headers %t/mips64-linux-musl %}
// RUN: %if sysroot-mips64-linux-musl %{ %kcc --target=mips64-linux-musl -std=c++20 -fsyntax-only -I %t/mips64-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mips64el-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mips64el-linux-gnu --emit-headers %t/mips64el-linux-gnu %}
// RUN: %if sysroot-mips64el-linux-gnu %{ %kcc --target=mips64el-linux-gnu -std=c++20 -fsyntax-only -I %t/mips64el-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target mips64el-linux-musl --emit-headers %t/mips64el-linux-musl %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kcc --target=mips64el-linux-musl -std=c++20 -fsyntax-only -I %t/mips64el-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-loongarch64-linux-gnu %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target loongarch64-linux-gnu --emit-headers %t/loongarch64-linux-gnu %}
// RUN: %if sysroot-loongarch64-linux-gnu %{ %kcc --target=loongarch64-linux-gnu -std=c++20 -fsyntax-only -I %t/loongarch64-linux-gnu -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target loongarch64-linux-musl --emit-headers %t/loongarch64-linux-musl %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kcc --target=loongarch64-linux-musl -std=c++20 -fsyntax-only -I %t/loongarch64-linux-musl -I %S/../../../../Lib/std/os/include %t/oracle.cpp %}
