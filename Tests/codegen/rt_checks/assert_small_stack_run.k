// Lib/rt/check_fail.c's assert failure fits a 4 KiB stack, with the
// runtime's crash entry and with a crash handler. A frame of 4096 bytes on
// the same stack faults. Bound at load: the dynamic linker's lazy binding
// takes more stack than the failure does.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, run-x86_64-linux-gnu
// DEFINE: %{cc} = %kcc --target=x86_64-linux-gnu -O2 -Wl,-z,now -iquote %S/../../../Lib %S/inputs/small_stack.c %S/../../../Lib/rt/check_fail.c
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %{cc} %S/../../../Lib/rt/crash.c -o %t.d/rt
// RUN: %{cc} -DKAIRO_RT_CRASH_HANDLER -DTEST_HANDLER -o %t.d/handler
// RUN: %t.d/rt control; test $? -eq 139
// RUN: %t.d/rt assert > %t.d/out 2>&1; test $? -eq 134
// RUN: %FileCheck %s < %t.d/out
// CHECK: here: assert n: mmm
// RUN: %t.d/handler assert > %t.d/h 2>&1; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=HANDLER < %t.d/h
// HANDLER: handler: here: assert n: mmm
