// RUN: rm -rf %t.d
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo %s --emit=llvm-ir -O1 --target=aarch64-linux-musl --cache-dir %t.d/a64 && %FileCheck %s --check-prefix=A64 < %t.d/a64/attr_cross.ll %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kairo %s --emit=llvm-ir -O1 --target=riscv64-linux-musl --cache-dir %t.d/rv && %FileCheck %s --check-prefix=RV64 < %t.d/rv/attr_cross.ll %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo %s --emit=llvm-ir -O1 --target=s390x-linux-musl --cache-dir %t.d/z && %FileCheck %s --check-prefix=S390 < %t.d/z/attr_cross.ll %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kairo %s --emit=llvm-ir -O1 --target=loongarch64-linux-musl --cache-dir %t.d/la && %FileCheck %s --check-prefix=LA < %t.d/la/attr_cross.ll %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kairo %s --emit=llvm-ir -O1 --target=mips64el-linux-musl --cache-dir %t.d/mips && %FileCheck %s --check-prefix=MIPS < %t.d/mips/attr_cross.ll %}
// RUN: %if sysroot-wasm32-wasi %{ %kairo %s --emit=llvm-ir -O1 --target=wasm32-wasi --mfeatures=+simd128 --cache-dir %t.d/wasm && %FileCheck %s --check-prefix=WASM < %t.d/wasm/attr_cross.ll %}
// RUN: %if sysroot-i686-linux-musl %{ %kairo %s --emit=llvm-ir -O1 --target=i686-linux-musl --cache-dir %t.d/x86 && %FileCheck %s --check-prefix=I686 < %t.d/x86/attr_cross.ll %}
//
// The attribute in each architecture's own form: plain feature
// names, the RISC-V extension form, AArch64's architecture feature for a
// level, s390x's backend names; an `arch=` level expanded to its features,
// and the function's CPU left as the file's.

eval if defined!(__aarch64__) {
    // A64: define {{.*}}@{{.*}}sve2fn{{.*}} #[[A:[0-9]+]]
    @target("sve2")
    pub fn sve2fn(x: f64) -> f64 { return x }

    // A64: define {{.*}}@{{.*}}lvlfn{{.*}} #[[B:[0-9]+]]
    @target("arch=armv8.3-a")
    pub fn lvlfn(x: f64) -> f64 { return x }

    // A64-DAG: attributes #[[A]] = {{{.*}}"target-cpu"="generic" "target-features"="{{.*}}+sve,+sve2{{.*}}"
    // A64-DAG: attributes #[[B]] = {{{.*}}"target-cpu"="generic" "target-features"="+CONTEXTIDREL2,+ccidx,+ccpp,+complxnum,+crc,+el2vmsa,+el3,+fp-armv8,+jsconv,+lor,+lse,+neon,+pan,+pan-rwv,+pauth,+ras,+rcpc,+rdm,+uaops,+v8.1a,+v8.2a,+v8.3a,+v8a,+vh{{.*}}"
}

eval if defined!(__riscv) {
    // RV64: define {{.*}}@{{.*}}vfn{{.*}} #[[A:[0-9]+]]
    @target("v")
    pub fn vfn(x: f64) -> f64 { return x }

    // RV64: define {{.*}}@{{.*}}lvlfn{{.*}} #[[B:[0-9]+]]
    @target("arch=rva23u64")
    pub fn lvlfn(x: f64) -> f64 { return x }

    // RV64-DAG: attributes #[[A]] = {{{.*}}"target-features"="{{.*}},+v,{{.*}}"
    // RV64-DAG: attributes #[[B]] = {{{.*}}"target-features"="{{.*}},+v,{{.*}},+zicond,{{.*}}"
}

eval if defined!(__s390x__) {
    // S390: define {{.*}}@{{.*}}vecfn{{.*}} #[[A:[0-9]+]]
    @target("vector")
    pub fn vecfn(x: f64) -> f64 { return x }

    // S390: define {{.*}}@{{.*}}lvlfn{{.*}} #[[B:[0-9]+]]
    @target("arch=arch12")
    pub fn lvlfn(x: f64) -> f64 { return x }

    // The tuning CPU is the file's: only features are added.
    // S390-DAG: attributes #[[A]] = {{{.*}}"target-features"="+vector"
    // S390-DAG: attributes #[[B]] = {{{.*}}"target-features"="{{.*}}+vector,+vector-enhancements-1,{{.*}}"
    // S390-NOT: "target-cpu"="arch12"
}

eval if defined!(__loongarch__) {
    // LA: define {{.*}}@{{.*}}lasxfn{{.*}} #[[A:[0-9]+]]
    @target("lasx")
    pub fn lasxfn(x: f64) -> f64 { return x }

    // LA: define {{.*}}@{{.*}}lvlfn{{.*}} #[[B:[0-9]+]]
    @target("arch=la64v1.1")
    pub fn lvlfn(x: f64) -> f64 { return x }

    // LA-DAG: attributes #[[A]] = {{{.*}}"target-features"="{{.*}}+lasx{{.*}}"
    // LA-DAG: attributes #[[B]] = {{{.*}}"target-features"="+64bit,+d,+div32,+f,+frecipe,+lam-bh,+lamcas,+ld-seq-sa,+lsx,+relax,+scq,+ual"
}

eval if defined!(__mips__) {
    // MIPS: define {{.*}}@{{.*}}msafn{{.*}} #[[A:[0-9]+]]
    @target("msa")
    pub fn msafn(x: f64) -> f64 { return x }

    // MIPS: attributes #[[A]] = {{{.*}}"target-features"="{{.*}}+msa{{.*}}"
}

eval if defined!(__wasm__) {
    // WASM: define {{.*}}@{{.*}}simdfn{{.*}} #[[A:[0-9]+]]
    @target("simd128")
    pub fn simdfn(x: f64) -> f64 { return x }

    // WASM: attributes #[[A]] = {{{.*}}"target-features"="{{.*}}+simd128{{.*}}"
}

eval if defined!(__i386__) {
    // I686: define {{.*}}@{{.*}}lvlfn{{.*}} #[[A:[0-9]+]]
    @target("arch=x86-64-v3")
    pub fn lvlfn(x: f64) -> f64 { return x }

    // I686: attributes #[[A]] = {{{.*}}"target-features"="+avx,+avx2,+bmi,+bmi2,+cmov,+crc32,+cx16,+cx8,+f16c,+fma,+fxsr,+lzcnt,+mmx,+movbe,+popcnt,+sahf,+sse,+sse2,+sse3,+sse4.1,+sse4.2,+ssse3,+x87,+xsave"
}

fn main() -> i32 { return 0 }
