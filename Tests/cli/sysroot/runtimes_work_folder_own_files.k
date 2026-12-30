// The runtimes stage lays libc++'s sources and headers into a work folder of
// its own, as copies. A hard link into the share would put the work folders
// of every sysroot build on one file.
//
// The kcc of this toolchain stands in for the real one: at the first compile
// that reads the laid headers it counts them, and those of them that have a
// second name, and refuses the compile, which ends the stage. FreeBSD's libc
// comes from the share, so little is compiled before that

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, ksys-share, shell, host-linux, host-x86_64
// RUN: rm -rf %t && python3 %S/inputs/ksys_env_rt.py %ksys %sysgen_share %t
// RUN: mv %t/tc/bin/kcc %t/tc/bin/kcc-real
// RUN: python3 %S/inputs/kcc_count_links.py --install %t/tc/bin/kcc %t/count
//
// RUN: { %t/tc/bin/ksys --share %t/share -j 1 build x86_64-unknown-freebsd --out %t/root 2>&1; echo "exit $?"; } | %FileCheck %s
// CHECK: ksys: x86_64-unknown-freebsd: stage runtimes
// CHECK: ksys: error [P010E]: stage runtimes failed: error: refused after the count
// CHECK: exit 3
//
// RUN: %FileCheck %s --check-prefix=OWN < %t/count
// OWN: {{[1-9][0-9][0-9][0-9]}} files, 0 with a second name
//
// RUN: rm -rf %t/rt %t/tc
