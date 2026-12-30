// A linked object that defines the crash or signal handler's symbol turns that
// handler's macro on, in ELF, Mach-O, COFF (32-bit x86 spells a C name with an
// underscore) and wasm. The oom handler's needs its define on every part. A
// reference to a symbol turns nothing on, nor does an input that cannot be read
// as an object: that one is left to the linker.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

eval if defined!(__KAIRO_SIGNAL_HANDLER_SET__) {
    compile_error!("signal handler found")
}

eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
    compile_error!("oom handler found")
}

// --- lit wiring -----------------------------------------------------------
// CHECK-DAG: "crash handler found"
// CHECK-DAG: "signal handler found"
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-musl -c %S/all.k -o %t.d/x86_64-linux-musl.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-musl %s %t.d/x86_64-linux-musl.o --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="oom handler found"
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target arm64-apple-macos -c %S/all.k -o %t.d/arm64-apple-macos.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target arm64-apple-macos %s %t.d/arm64-apple-macos.o --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="oom handler found"
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-pc-windows-msvc -c %S/all.k -o %t.d/x86_64-pc-windows-msvc.o %}
// RUN: %if sysroot-x86_64-windows-msvc %{ { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-pc-windows-msvc %s %t.d/x86_64-pc-windows-msvc.o --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="oom handler found" %}
// RUN: %if sysroot-i686-windows-msvc %{ %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target i686-pc-windows-msvc -c %S/all.k -o %t.d/i686-pc-windows-msvc.o %}
// RUN: %if sysroot-i686-windows-msvc %{ { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target i686-pc-windows-msvc %s %t.d/i686-pc-windows-msvc.o --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="oom handler found" %}
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target wasm32-wasi -c %S/all.k -o %t.d/wasm32-wasi.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target wasm32-wasi %s %t.d/wasm32-wasi.o --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="oom handler found"
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-musl -c %S/ref.k -o %t.d/ref.o
// RUN: printf '\177ELF\002\001\001kairo_crash_handler' > %t.d/torn.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-musl %s %t.d/ref.o %t.d/torn.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// NONE-NOT: handler found
