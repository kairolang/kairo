// Scripts/release.py smoke prints a failed program's exit code and the last 40
// lines of its output, and skips the check of the host's sysroot only where the
// archive ships none

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 -B %S/inputs/archive_test_output/check.py %S/../../../Scripts %t.d x86_64-unknown-freebsd | %FileCheck %s --check-prefixes=CHECK,NOROOT
// RUN: python3 -B %S/inputs/archive_test_output/check.py %S/../../../Scripts %t.d x86_64-linux-musl | %FileCheck %s --check-prefixes=CHECK,ROOT
// CHECK: PASS  header check of bin/
// CHECK: PASS  kairo --version names kairo-9.9.9
// CHECK: FAIL  kairo hello
// CHECK-NEXT: exit 7: {{.*}}kairo hello.k -o hello
// CHECK-NEXT: | line 11{{$}}
// CHECK: | line 50{{$}}
// CHECK-NEXT: FAIL
// CHECK: FAIL  kcc C++ hello
// CHECK-NEXT: exit 3: {{.*}}kcc h.cc -o hcc
// CHECK-NEXT: | no output
// NOROOT-NEXT: SKIP  ksys validate  (the archive ships no host root: ksys builds it on first use)
// ROOT-NEXT: FAIL  ksys validate  (no host root 
// CHECK-NEXT: exit 1
