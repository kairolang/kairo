// A debugger override that names no runnable file is a one-line error from
// the launcher with exit 127, not a Python traceback.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: lldb
// RUN: { env LLDB=%t.missing-lldb %kairo-lldb --version 2>&1; echo "exit=$?"; } | %FileCheck %s
// CHECK: {{kairo-lldb|kairo_debugger.py}}: cannot run lldb '{{.*}}missing-lldb': No such file or directory
// CHECK-NOT: Traceback
// CHECK: exit=127
