// RUN: %kairo --check-target-levels --target=x86_64-linux-musl | %FileCheck %s --check-prefix=X86 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=x86_64-linux-muslx32 | %FileCheck %s --check-prefix=X86 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=i686-linux-musl | %FileCheck %s --check-prefix=X86 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=aarch64-linux-musl | %FileCheck %s --check-prefix=A64 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=aarch64_be-linux-musl | %FileCheck %s --check-prefix=A64 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=riscv64-linux-musl | %FileCheck %s --check-prefix=RV64 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=riscv32-unknown-none-elf | %FileCheck %s --check-prefix=RV32 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=wasm32-wasi | %FileCheck %s --check-prefix=WASM --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=loongarch64-linux-musl | %FileCheck %s --check-prefix=LA --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=s390x-linux-musl | %FileCheck %s --check-prefix=S390 --implicit-check-not=mismatch
// RUN: %kairo --check-target-levels --target=armv7-linux-musleabihf | %FileCheck %s --check-prefix=ARM
// RUN: %kairo --check-target-levels --target=powerpc64le-linux-musl | %FileCheck %s --check-prefix=PPC
// RUN: %kairo --check-target-levels --target=mips64el-linux-musl | %FileCheck %s --check-prefix=MIPS
// RUN: not %kairo --check-target-levels --check-target-levels-drop=x86-64-v3:fma --target=x86_64-linux-musl | %FileCheck %s --check-prefix=DROP
// RUN: not %kairo --check-target-levels --check-target-levels-drop=arch12:vector-enhancements-1 --target=s390x-linux-musl | %FileCheck %s --check-prefix=DROPZ
// RUN: not %kairo --check-target-levels --check-target-levels-drop=armv8.1-a:lse --target=aarch64-linux-musl | %FileCheck %s --check-prefix=DROPA
// RUN: not %kairo --check-target-levels --check-target-levels-drop=armv8.2-a:ras --target=aarch64-linux-musl | %FileCheck %s --check-prefix=DROPA2
//
// The `arch=` levels are one table in the compiler, checked against the
// bundled LLVM: for every row, the backend subtarget the option
// `-march=<level>` (`-mcpu=<level>` on wasm32) makes has exactly the
// architecture's baseline plus the row's features and what they imply.
// A row that drifts from LLVM is reported, so a wrong table fails here.
// An AArch64 row adds the architecture feature, which implies most of what
// it lists, so its list is also checked alone: a name missing from it is
// caught as well.

// X86:      ok x86-64
// X86-NEXT: ok x86-64-v2
// X86-NEXT: ok x86-64-v3
// X86-NEXT: ok x86-64-v4

// A64:      ok armv8-a
// A64-NEXT: ok armv8.1-a
// A64-NEXT: ok armv8.2-a
// A64-NEXT: ok armv8.3-a
// A64-NEXT: ok armv8.4-a
// A64-NEXT: ok armv8.5-a
// A64-NEXT: ok armv8.6-a
// A64-NEXT: ok armv8.7-a
// A64-NEXT: ok armv8.8-a
// A64-NEXT: ok armv8.9-a
// A64-NEXT: ok armv9-a
// A64-NEXT: ok armv9.1-a
// A64-NEXT: ok armv9.2-a
// A64-NEXT: ok armv9.3-a
// A64-NEXT: ok armv9.4-a
// A64-NEXT: ok armv9.5-a
// A64-NEXT: ok armv9.6-a
// A64-NEXT: ok armv9.7-a

// RV64:      ok rvi20u64
// RV64-NEXT: ok rva20u64
// RV64-NEXT: ok rva22u64
// RV64-NEXT: ok rva23u64
// RV64-NEXT: ok rvb23u64

// RV32: ok rvi20u32

// WASM:      ok mvp
// WASM-NEXT: ok lime1

// LA:      ok la64v1.0
// LA-NEXT: ok la64v1.1

// S390:      ok arch8
// S390-NEXT: ok arch9
// S390-NEXT: ok arch10
// S390-NEXT: ok arch11
// S390-NEXT: ok arch12
// S390-NEXT: ok arch13
// S390-NEXT: ok arch14
// S390-NEXT: ok arch15

// ARM: armv7 has no levels
// PPC: powerpc64le has no levels
// MIPS: mips64el has no levels

// DROP: ok x86-64-v2
// DROP-NEXT: mismatch x86-64-v3: the level has fma that the row does not give;
// DROP-NEXT: ok x86-64-v4

// DROPZ: mismatch arch12: the level has vector-enhancements-1 that the row does not give;

// DROPA: ok armv8-a
// DROPA-NEXT: mismatch armv8.1-a: the level has lse that the row does not list;
// DROPA2: mismatch armv8.2-a: the level has ras that the row does not list;
