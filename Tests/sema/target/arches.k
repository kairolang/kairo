// RUN: %if sysroot-aarch64-linux-musl %{ { %kairo %s --type-check-only --target aarch64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=A64 --implicit-check-not=error %}
// RUN: %if sysroot-armv7-linux-musl %{ { %kairo %s --type-check-only --target armv7-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=ARM --implicit-check-not=error %}
// RUN: %if sysroot-riscv64-linux-musl %{ { %kairo %s --type-check-only --target riscv64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=RV64 --implicit-check-not=error %}
// RUN: %if sysroot-s390x-linux-musl %{ { %kairo %s --type-check-only --target s390x-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=S390 --implicit-check-not=error %}
// RUN: %if sysroot-loongarch64-linux-musl %{ { %kairo %s --type-check-only --target loongarch64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=LA --implicit-check-not=error %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ { %kairo %s --type-check-only --target powerpc64le-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=PPC --implicit-check-not=error %}
// RUN: %if sysroot-mips64el-linux-musl %{ { %kairo %s --type-check-only --target mips64el-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=MIPS --implicit-check-not=error %}
// RUN: %if sysroot-wasm32-wasi %{ { %kairo %s --type-check-only --target wasm32-wasi 2>&1 || true; } | %FileCheck %s --check-prefix=WASM --implicit-check-not=error %}
// RUN: %if sysroot-wasm32-wasi %{ { %kairo %s --type-check-only --target wasm32-wasi --mfeatures=+simd128 2>&1 || true; } | %FileCheck %s --check-prefix=SIMD --implicit-check-not=SC001E --allow-empty %}
//
// Feature names are the backend's for the compile's architecture,
// and `arch=` names a level of its table: an ISA version or
// profile, never a CPU name. 32-bit ARM, PowerPC and MIPS have no levels.
// On wasm32 every feature a `@target` adds must already be in the build's
// level: a module is validated whole when it loads.

eval if defined!(__aarch64__) {
    @target("sve2")
    fn a64_sve2() { }

    @target("arch=armv8.2-a")
    fn a64_level() { }

    @target("arch=armv9-a,sve2p1")
    fn a64_level_names() { }

    // A64: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown target feature 'avx2' for aarch64
    @target("avx2")
    fn a64_x86() { }

    // A64: arches.k:[[@LINE+2]]:13: error [SC144E]: unknown arch level 'x86-64-v3' for aarch64
    // A64: arches.k:[[@LINE+1]]:13: note [I900N]: the levels are armv8-a, armv8.1-a, armv8.2-a, armv8.3-a, armv8.4-a, armv8.5-a, armv8.6-a, armv8.7-a, armv8.8-a, armv8.9-a, armv9-a, armv9.1-a, armv9.2-a, armv9.3-a, armv9.4-a, armv9.5-a, armv9.6-a and armv9.7-a
    @target("arch=x86-64-v3")
    fn a64_other() { }
}

eval if defined!(__arm__) {
    @target("vfp4")
    fn arm_vfp4() { }

    // ARM: arches.k:[[@LINE+1]]:13: error [SC144E]: armv7 has no 'arch=' levels; name the features
    @target("arch=armv7-a")
    fn arm_level() { }
}

eval if defined!(__riscv) {
    @target("v")
    fn rv_v() { }

    @target("arch=rva23u64")
    fn rv_rva23() { }

    @target("arch=rvi20u64")
    fn rv_rvi20() { }

    // RV64: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown arch level 'rva23s64' for riscv64
    @target("arch=rva23s64")
    fn rv_supervisor() { }
}

eval if defined!(__s390x__) {
    @target("vector")
    fn z_vector() { }

    @target("arch=arch12")
    fn z_level() { }

    // `vx` is clang's flag name, not the backend's feature.
    // S390: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown target feature 'vx' for s390x
    @target("vx")
    fn z_vx() { }

    // S390: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown arch level 'z14' for s390x
    @target("arch=z14")
    fn z_cpu() { }

    // S390: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown arch level 'arch16' for s390x
    @target("arch=arch16")
    fn z_future() { }
}

eval if defined!(__loongarch__) {
    @target("lasx")
    fn la_lasx() { }

    @target("arch=la64v1.1")
    fn la_level() { }

    // LA: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown arch level 'la464' for loongarch64
    @target("arch=la464")
    fn la_cpu() { }
}

eval if defined!(__powerpc64__) {
    @target("vsx")
    fn ppc_vsx() { }

    // PPC: arches.k:[[@LINE+1]]:13: error [SC144E]: powerpc64le has no 'arch=' levels; name the features
    @target("arch=power9")
    fn ppc_level() { }
}

eval if defined!(__mips__) {
    @target("msa")
    fn mips_msa() { }

    // MIPS: arches.k:[[@LINE+1]]:13: error [SC144E]: mips64el has no 'arch=' levels; name the features
    @target("arch=mips64r5")
    fn mips_level() { }
}

eval if defined!(__wasm__) {
    @target("arch=mvp")
    fn wasm_mvp() { }

    // WASM: arches.k:[[@LINE+3]]:13: error [SC001E]: '@target("simd128")' needs 'simd128' in the build's level on wasm32
    // WASM: arches.k:[[@LINE+2]]:13: note [I900N]: a module that contains the instruction does not load on an engine without it, called or not
    // WASM: arches.k:[[@LINE+1]]:13: note [I900N]: build with the feature instead
    @target("simd128")
    fn wasm_simd() { }

    // WASM: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown arch level 'generic' for wasm32
    @target("arch=generic")
    fn wasm_generic() { }

    // WASM: arches.k:[[@LINE+1]]:13: error [SC144E]: unknown arch level 'bleeding-edge' for wasm32
    @target("arch=bleeding-edge")
    fn wasm_edge() { }
}


// SIMD-NOT: needs 'simd128'

fn main() -> i32 { return 0 }
