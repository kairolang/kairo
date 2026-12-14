// The fit check of a runtime array is two compare-and-branch pairs on the
// hot path: the length against the per-array cap (256 KiB of u64), then the
// stack pointer less the size against the thread's slot, read local-exec.

@no_inline
fn sink(p: *u64) { }

fn work(n: usize) -> u64 {
    var a: [u64; n]
    sink(&a[0])
    return a[0]
}

fn main() -> i32 {
    return work(4) as i32
}

// --- lit wiring ---
// REQUIRES: host-x86_64, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.dir && mkdir -p %t.dir
// RUN: cd %t.dir && %kairo %s --target=x86_64-linux-musl --tls-model=local-exec -O2 -S -o %t.dir/out.s
// RUN: %FileCheck %s --check-prefix=ASM --input-file=%t.dir/out.s
// ASM-LABEL: {{.*}}4workEm:
// ASM:       cmpq $32769, %rdi
// ASM-NEXT:  jae
// ASM:       cmpq %fs:__kairo_stack_low@TPOFF, %r{{[a-z0-9]+}}
// ASM-NEXT:  jb
