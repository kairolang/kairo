// The argument record's init function (Lib/os/include/start_hosted.cc) per
// target: priority 101, ahead of every library and program initializer,
// taking what that target's loader passes. macOS passes argc, argv, envp
// and apple; FreeBSD and glibc argc, argv and envp; musl and NetBSD nothing,
// so the record is found from environ. Windows and WASI record nothing:
// their arguments are read from the OS when asked for. Each compiles with
// no warning, since the runtime compiles inside a user's build.

// APPLE: @llvm.global_ctors = {{.*}} { i32 101, ptr @_ZL15os_start_hostediPPcS0_S0_,
// ARGS:  @llvm.global_ctors = {{.*}} { i32 101, ptr @_ZL15os_start_hostediPPcS0_,
// WALK-DAG: @llvm.global_ctors = {{.*}} { i32 101, ptr @_ZL15os_start_hostedv,
// WALK-DAG: @environ = external
// NONE-NOT: llvm.global_ctors

// Mach-O runs initializers in link order, not by priority: the record's
// object is the link's first.
// MACHO: {{.*}}/kairo/start_hosted.o

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %bundled_clang --target=arm64-apple-macosx -ffreestanding -nostdlibinc -nostdinc++ -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=APPLE
// RUN: %bundled_clang --target=x86_64-unknown-freebsd -ffreestanding -nostdlibinc -nostdinc++ -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=ARGS
// RUN: %bundled_clang --target=x86_64-unknown-netbsd -ffreestanding -nostdlibinc -nostdinc++ -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=WALK
// RUN: %bundled_clang --target=x86_64-unknown-linux-musl -ffreestanding -nostdlibinc -nostdinc++ -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=WALK
// RUN: %bundled_clang --target=x86_64-w64-windows-gnu -ffreestanding -nostdlibinc -nostdinc++ -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=NONE
// RUN: %bundled_clang --target=wasm32-unknown-wasip1 -ffreestanding -nostdlibinc -nostdinc++ -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=NONE
// glibc and musl are told apart by their headers: each with its sysroot.
// RUN: %if sysroot-x86_64-linux-musl %{ %kcc --target=x86_64-linux-musl -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=WALK %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kcc --target=x86_64-linux-gnu -Wall -Wextra -Werror -S -emit-llvm -o - %S/../../Lib/os/include/start_hosted.cc | %FileCheck %s --check-prefix=ARGS %}
// --print-ld-args stops before the link, so no macOS SDK is needed.
// RUN: rm -rf %t.d && %kairo %s --target=x86_64-apple-macosx --print-ld-args -o %t.d/mac.exe --cache-dir %t.d > %t.ld
// RUN: tr ' ' '\n' < %t.ld | grep '\.o$' | sed -n 1p | %FileCheck %s --check-prefix=MACHO
