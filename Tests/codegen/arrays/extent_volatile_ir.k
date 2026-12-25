// An array extent that reads a volatile variable is that read: the storage
// is sized by the loaded value, whether the variable is a `var` or a `const`,
// a local or a global, and whatever expression, alias or second name it goes
// through. The same extent over a plain local keeps its fixed storage. An
// array converted with `as` has the length of its source, so the extent the
// conversion names sizes nothing; a parameter's extent is read once, to test
// the length of the argument.

type Reg = volatile usize

const LIMIT: volatile usize = 40

var g: u8 = 0

@no_inline
fn sink(p: *u8) {
    g = *p
}

fn by_local() -> u8 {
    var n: volatile usize = 40
    var a: [u8; n]
    sink(&a[0])
    return a[3]
}

fn by_expr() -> u8 {
    var n: volatile usize  = 40
    var a: [u8; n * 2 + 1]
    sink(&a[0])
    return a[3]
}

fn by_alias() -> u8 {
    var n: Reg     = 40
    var a: [u8; n]
    sink(&a[0])
    return a[3]
}

fn by_copy() -> u8 {
    var n: volatile usize = 40
    var m                 = n
    var a: [u8; m]
    sink(&a[0])
    return a[3]
}

fn by_const() -> u8 {
    const n: volatile usize = 40
    var   a: [u8; n]
    sink(&a[0])
    return a[3]
}

fn by_const_copy() -> u8 {
    const n: volatile usize = 40
    const m                 = n
    var   a: [u8; m]
    sink(&a[0])
    return a[3]
}

fn by_global() -> u8 {
    var a: [u8; LIMIT]
    sink(&a[0])
    return a[3]
}

fn by_count() -> u8 {
    var n: volatile usize = 40
    var a                 = [7u8; n]
    sink(&a[0])
    return a[3]
}

fn by_plain() -> u8 {
    var n: usize   = 40
    var a: [u8; n]
    sink(&a[0])
    return a[3]
}

fn by_cast(const a: [u8; 40]) -> u8 {
    const n: volatile usize = 40
    var   b                 = a as [u8; n]
    sink(&b[0])
    return b.size() as u8
}

fn by_param(const a: [u8; LIMIT]) -> u8 {
    return a[3]
}

fn main() -> i32 {
    const c: [u8; 40] = [7u8; 40]
    var   p           = by_param(c as [u8; LIMIT])
    var s = by_local() + by_expr() + by_alias() + by_copy() + by_const()
    s += by_const_copy() + by_global() + by_count() + by_plain()
    s += by_cast(c) + p
    return s
}

// --- lit wiring ---
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t && cd %t && %kairo %s -O1 --target=x86_64-linux-musl --emit llvm-ir -o %t/out.ll
// RUN: %FileCheck %s --input-file=%t/out.ll
// CHECK-LABEL: define {{.*}}8by_localEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}7by_exprEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[D:%[^ ]+]] = shl i64 [[N]], 1
// CHECK:       [[E:%[^ ]+]] = {{add|or disjoint}} {{.*}}i64 [[D]], 1
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[E]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}8by_aliasEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}7by_copyEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}8by_constEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}13by_const_copyEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}9by_globalEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr @{{.*}}5LIMITE,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}8by_countEv(
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr %n,
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 [[N]], i64 0
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-LABEL: define {{.*}}8by_plainEv(
// CHECK-NOT:   load volatile
// CHECK:       alloca [40 x i8], align 16
// CHECK-NOT:   alloca i8, i64 %
// CHECK-LABEL: define {{.*}}7by_castERA40_Kh(
// CHECK-NOT:   load volatile
// CHECK:       [[S:%[^ ]+]] = select i1 {{%[^ ]+}}, i64 40, i64 0
// CHECK-NOT:   load volatile
// CHECK:       alloca i8, i64 [[S]], align 16
// CHECK-NOT:   load volatile
// CHECK:       ret i8 40
// CHECK-LABEL: define {{.*}}8by_paramE
// CHECK:       [[N:%[^ ]+]] = load volatile i64, ptr @{{.*}}5LIMITE,
// CHECK:       icmp eq i64 %a.coerce1, [[N]]
// CHECK-NOT:   load volatile
// CHECK:       {{^}}}
// CHECK-LABEL: define {{.*}} @main(
