// kos/linux.hh, the C++ side of std::os::linux, compiles for every Linux
// target: its syscall primitive exists for the arch, and every static_assert
// pinning a kernel struct (kernel_sigset, kernel_sigaction, kernel_termios,
// statx, linux_dirent64, epoll_event, the socket addresses) holds against
// that target's libc and ABI. A target lit has no sysroot for is skipped.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t
// RUN: echo '#include "kos/linux.hh"' > %t/layout.cpp
// RUN: %if sysroot-x86_64-linux-gnu %{ %kcc --target=x86_64-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kcc --target=x86_64-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-i686-linux-gnu %{ %kcc --target=i686-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-i686-linux-musl %{ %kcc --target=i686-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-aarch64-linux-gnu %{ %kcc --target=aarch64-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kcc --target=aarch64-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-aarch64_be-linux-gnu %{ %kcc --target=aarch64_be-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ %kcc --target=aarch64_be-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-armv6-linux-musl %{ %kcc --target=armv6-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-armv7-linux-gnueabihf %{ %kcc --target=armv7-linux-gnueabihf -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-armv7-linux-musl %{ %kcc --target=armv7-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-thumbv7-linux-musl %{ %kcc --target=thumbv7-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-riscv64-linux-gnu %{ %kcc --target=riscv64-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kcc --target=riscv64-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-riscv32-linux-gnu %{ %kcc --target=riscv32-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-riscv32-linux-musl %{ %kcc --target=riscv32-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-powerpc-linux-gnu %{ %kcc --target=powerpc-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kcc --target=powerpc-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-powerpc64-linux-gnu %{ %kcc --target=powerpc64-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kcc --target=powerpc64-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-powerpc64le-linux-gnu %{ %kcc --target=powerpc64le-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kcc --target=powerpc64le-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-s390x-linux-gnu %{ %kcc --target=s390x-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-s390x-linux-musl %{ %kcc --target=s390x-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mips-linux-gnu %{ %kcc --target=mips-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mips-linux-musl %{ %kcc --target=mips-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mipsel-linux-gnu %{ %kcc --target=mipsel-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kcc --target=mipsel-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mips64-linux-gnu %{ %kcc --target=mips64-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mips64-linux-musl %{ %kcc --target=mips64-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mips64el-linux-gnu %{ %kcc --target=mips64el-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kcc --target=mips64el-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-loongarch64-linux-gnu %{ %kcc --target=loongarch64-linux-gnu -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kcc --target=loongarch64-linux-musl -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t/layout.cpp %}
