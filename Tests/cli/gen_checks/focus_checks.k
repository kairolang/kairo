// Tests/gen_checks.py --focus ignores a name that only a template parameter
// carries, and keeps a dropped namespace chunk that the kept namespace's glob
// check would match first. Tests/gen_checks_focus_selfcheck.py runs both on a
// hand-made dump.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/../../gen_checks_focus_selfcheck.py | %FileCheck %s
// CHECK: template parameter name keeps no helper
// CHECK-NEXT: dropped namespace before a kept one is kept
