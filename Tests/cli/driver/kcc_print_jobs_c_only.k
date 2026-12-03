// kcc -### lists only the jobs the run starts: a C-only run has no Kairo
// compile, so no Kairo cc1 line (the one carrying -D__kairo_env_gnu__=1)
// and no <injected> main file. Runs that name a .k keep it; see
// target_canonical.k and target_os_floor.k.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t
// RUN: printf 'int main(void) { return 0; }\n' > %t/c.c
// RUN: %kcc --target=aarch64-linux-gnu -### -c %t/c.c > %t/c.out 2>&1
// RUN: %FileCheck %s < %t/c.out
// RUN: %FileCheck %s --check-prefix=NOKAIRO < %t/c.out
// CHECK:       -main-file-name c.c
// NOKAIRO-NOT: __kairo_env_gnu__
// NOKAIRO-NOT: <injected>
//
// With a .k input the Kairo line is back.
// RUN: %kcc --target=aarch64-linux-gnu -### -c %s %t/c.c > %t/k.out 2>&1
// RUN: %FileCheck %s --check-prefix=WITHK < %t/k.out
// WITHK: -D__kairo_env_gnu__=1
