// The generic f-string put names no type the target lacks: a `<T: type>`
// body formatting f16, bf16, f128 and i128 compiles on targets without f80
// or with another `long double`, each instance taking FmtBuf's put for its
// type.

fn <T: type> one(x: T) -> string { return f"{x}" }

pub fn run() -> string {
    var h: f16  = 1.5
    var g: bf16 = 2.5
    var q: f128 = 4.125
    var a: i128 = -5
    return one(h) + one(g) + one(q) + one(a) + one(0.5)
}

// --- lit wiring ---
// REQUIRES: clang
// REQUIRES: sysroot-aarch64-linux-musl
// REQUIRES: sysroot-x86_64-windows-msvc
// REQUIRES: sysroot-riscv64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo -fduck-generics %s -c --target=aarch64-linux-musl -o %t.d/a.o --cache-dir %t.d/a
// RUN: %kairo -fduck-generics %s -c --target=x86_64-windows-msvc -o %t.d/b.o --cache-dir %t.d/b
// RUN: %kairo -fduck-generics %s -c --target=riscv64-linux-musl -o %t.d/c.o --cache-dir %t.d/c
