// The env macro the driver predefines names the family the library tests
// (gnu, musl, android, eabi), not the triple's raw spelling, so
// __builtin_target_info().env is not Unknown on hard-float ARM, gnux32 or
// eabihf targets. kcc reaches the same driver; -### prints the cc1 lines
// without running them.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kcc --target=armv7-unknown-linux-gnueabihf -### -c %s > %t/gnuhf.out 2>&1
// RUN: %FileCheck %s --check-prefix=GNU < %t/gnuhf.out
// RUN: %kcc --target=armv7-unknown-linux-gnueabi -### -c %s > %t/gnueabi.out 2>&1
// RUN: %FileCheck %s --check-prefix=GNU < %t/gnueabi.out
// RUN: %kcc --target=x86_64-unknown-linux-gnux32 -### -c %s > %t/x32.out 2>&1
// RUN: %FileCheck %s --check-prefix=GNU < %t/x32.out
// GNU-NOT: __kairo_env_gnu{{[a-z0-9]}}
// GNU:     -D__kairo_env_gnu__=1
//
// RUN: %kcc --target=armv7-unknown-linux-musleabihf -### -c %s > %t/muslhf.out 2>&1
// RUN: %FileCheck %s --check-prefix=MUSL < %t/muslhf.out
// MUSL-NOT: __kairo_env_musl{{[a-z0-9]}}
// MUSL:     -D__kairo_env_musl__=1
//
// RUN: %kcc --target=armv7-unknown-linux-androideabi -### -c %s > %t/android.out 2>&1
// RUN: %FileCheck %s --check-prefix=ANDROID < %t/android.out
// ANDROID: -D__kairo_env_android__=1
