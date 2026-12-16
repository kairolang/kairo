// RUN: %if sysroot-i686-linux-musl %{ { %kairo %s --type-check-only --target i686-linux-musl --mcpu=i686 2>&1 || true; } | %FileCheck %s --check-prefix=I686 --implicit-check-not=error %}
// RUN: %if sysroot-i686-linux-musl %{ { %kairo %s --type-check-only --target i686-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=SSE2 --allow-empty --implicit-check-not=error %}
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --check-prefix=X64 --allow-empty --implicit-check-not=error
//
// The x86 `arch=` levels count from the x86-64 baseline. A 32-bit x86 build
// below it gains that baseline's features from `arch=x86-64`, so a call to
// such a function from code without them needs `unsafe`. The default i686
// level and every x86-64 build already have them.

@target("arch=x86-64")
fn lvl() -> i32 { return 1 }

fn main() -> i32 {
    // I686: level_baseline_i686.k:[[@LINE+2]]:12: error [SC433E]: call to 'lvl' needs target features 'fxsr', 'mmx', 'sse' and 'sse2', which 'main' is not built with
    // I686: level_baseline_i686.k:[[@LINE+1]]:12: note [I900N]: check the CPU first, or add '@target("fxsr,mmx,sse,sse2")' to 'main'
    return lvl()
}

// SSE2-NOT: error
// X64-NOT: error
