// The sanitizer runtimes need a dynamically linked glibc Linux executable:
// a link for the static-only musl sysroot, or with --static, is an error that
// names the way out, before any runtime is looked for.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d

// REQUIRES: sysroot-x86_64-linux-musl
// RUN: { %kairo %s --target=x86_64-linux-musl -fsanitize-address --print-ld-args --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --check-prefix=MUSL
// MUSL: error [L002E]: -fsanitize-address: the AddressSanitizer runtime needs a dynamically linked glibc Linux target, and x86_64{{.*}}linux-musl is not one; pass --target=x86_64-linux-gnu

// REQUIRES: sysroot-x86_64-linux-gnu
// RUN: { %kairo %s --target=x86_64-linux-gnu --static -fsanitize-thread --print-ld-args --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --check-prefix=STATIC
// STATIC: error [L002E]: -fsanitize-thread: the ThreadSanitizer runtime cannot be linked into a static executable; drop --static
