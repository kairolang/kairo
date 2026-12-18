// `@link_section("name")` puts a free function or a global variable in
// the named linker section instead of the default .data or .text: an
// initialized global, a dynamically initialized one, a function and a
// generic function's instance.

var plain: i32 = 1

@link_section(".kt_const")
var in_const: i32 = 5

@link_section(".kt_dyn")
var in_dyn: i32 = compute()

@link_section(".kt_text")
fn in_text() -> i32 {
    return 7
}

@link_section(".kt_generic")
fn <T> in_generic(x: T) -> T {
    return x
}

fn compute() -> i32 {
    return 3
}

fn main() -> i32 {
    return in_text() + in_const + in_dyn + in_generic<i32>(plain) - 16
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=x86_64-linux-musl -c -O0 --emit=llvm-ir --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IR < %t.d/ir/link_section.ll
// IR-DAG: @{{[A-Za-z0-9_]*}}5plain{{[A-Za-z0-9_]*}} = global i32 1, align 4
// IR-DAG: @{{[A-Za-z0-9_]*}}in_const{{[A-Za-z0-9_]*}} = global i32 5, section ".kt_const", align 4
// IR-DAG: @{{[A-Za-z0-9_]*}}in_dyn{{[A-Za-z0-9_]*}} = global i32 0, section ".kt_dyn", align 4
// IR-DAG: define {{.*}}@{{[A-Za-z0-9_]*}}in_text{{[A-Za-z0-9_]*}}() {{.*}}section ".kt_text"
// IR-DAG: define {{.*}}@{{[A-Za-z0-9_]*}}in_generic{{[A-Za-z0-9_]*}}({{.*}}section ".kt_generic"
