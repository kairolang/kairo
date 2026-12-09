// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/base
// RUN: %FileCheck %s --check-prefix=BASE < %t.d/base/attr_ir.ll
// RUN: %kairo %s --emit=asm -O1 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/asm
// RUN: %FileCheck %s --check-prefix=ASM < %t.d/asm/attr_ir.s
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu=skylake-avx512 --cache-dir %t.d/skx
// RUN: %FileCheck %s --check-prefix=SKX < %t.d/skx/attr_ir.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --march=x86-64-v3 --cache-dir %t.d/v3
// RUN: %FileCheck %s --check-prefix=V3 < %t.d/v3/attr_ir.ll
//
// `@target` is the backend's per-function target attribute with the named
// features and, for `arch=<level>`, the level's features, never the
// backend's own `arch=`: the function keeps the file's CPU and
// tuning, and only gains features. Its lane operators become the
// instructions of its features: 256-bit integer adds are AVX2 in a
// baseline file, SSE without the attribute, and a 512-bit add still
// compiles. A function that used the 256-bit registers clears their upper
// state before it returns.

// BASE: define {{.*}}@_ZN7attr_ir4add8{{.*}} #[[ADD8:[0-9]+]]
// ASM-LABEL: _ZN7attr_ir4add8{{.*}}:
// ASM: vpaddd {{.*}}%ymm
// ASM: vzeroupper
// ASM: ret
@target("avx2")
pub fn add8(a: *__builtin_i32x8, b: *__builtin_i32x8, out: *__builtin_i32x8) { *out = *a + *b }

// BASE: define {{.*}}@_ZN7attr_ir5base8{{.*}} #[[BASE8:[0-9]+]]
// ASM-LABEL: _ZN7attr_ir5base8{{.*}}:
// ASM-NOT: ymm
// ASM: paddd {{.*}}%xmm
// ASM: ret
pub fn base8(a: *__builtin_i32x8, b: *__builtin_i32x8, out: *__builtin_i32x8) { *out = *a + *b }

// ASM-LABEL: _ZN7attr_ir5add16{{.*}}:
// ASM: vaddps {{.*}}%ymm
// ASM: ret
@target("avx2")
pub fn add16(a: *__builtin_f32x16, b: *__builtin_f32x16, out: *__builtin_f32x16) { *out = *a + *b }

// BASE: define {{.*}}@_ZN7attr_ir3lvl{{.*}} #[[LVL:[0-9]+]]
// V3: define {{.*}}@_ZN7attr_ir3lvl{{.*}} #[[V3LVL:[0-9]+]]
@target("arch=x86-64-v3,aes")
pub fn lvl(a: i32) -> i32 { return a }

// SKX: define {{.*}}@_ZN7attr_ir2v2{{.*}} #[[SKXV2:[0-9]+]]
// V3: define {{.*}}@_ZN7attr_ir2v2{{.*}} #[[V3V2:[0-9]+]]
@target("arch=x86-64-v2")
pub fn v2(a: i32) -> i32 { return a }

// V3: define {{.*}}@_ZN7attr_ir5plain{{.*}} #[[V3V2]]
pub fn plain(a: i32) -> i32 { return a }

fn main() -> i32 { return 0 }

// BASE-DAG: attributes #[[ADD8]] = {{{.*}}"target-cpu"="x86-64" "target-features"="+avx,+avx2,+cmov,+crc32,+cx8,+fxsr,+mmx,+popcnt,+sse,+sse2,+sse3,+sse4.1,+sse4.2,+ssse3,+x87,+xsave" "tune-cpu"="generic" }
// BASE-DAG: attributes #[[BASE8]] = {{{.*}}"target-cpu"="x86-64" "target-features"="+cmov,+cx8,+fxsr,+mmx,+sse,+sse2,+x87" "tune-cpu"="generic" }
// BASE-DAG: attributes #[[LVL]] = {{{.*}}"target-cpu"="x86-64" "target-features"="+aes,+avx,+avx2,+bmi,+bmi2,+cmov,+crc32,+cx16,+cx8,+f16c,+fma,+fxsr,+lzcnt,+mmx,+movbe,+popcnt,+sahf,+sse,+sse2,+sse3,+sse4.1,+sse4.2,+ssse3,+x87,+xsave" "tune-cpu"="generic" }

// A level below the file's adds nothing and removes nothing: AVX-512 stays.
// SKX: attributes #[[SKXV2]] = {{{.*}}"target-cpu"="skylake-avx512" "target-features"="{{.*}}+avx512f{{.*}}"

// The file's own level changes nothing: the level function and the plain
// one share their attributes.
// V3: attributes #[[V3V2]] = {{{.*}}"target-cpu"="x86-64-v3" "target-features"="{{.*}}+avx2{{.*}}+fma{{.*}}"
