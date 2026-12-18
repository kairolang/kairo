// Tests/gen_checks.py keeps the dump flag of a cxx block's RUN line (it wrote
// --print-ir over --print-ir-no-deps) and keeps the global main thunk in a
// --focus block. Tests/gen_checks_selfcheck.py runs both on a hand-made dump.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/../../gen_checks_selfcheck.py | %FileCheck %s
// CHECK: dump flag read from the RUN line
// CHECK-NEXT: dump flag kept in the RUN line
// CHECK-NEXT: dump flag recorded on the BEGIN line
// CHECK-NEXT: focus keeps the main thunk
