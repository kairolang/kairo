// The editor shows a line that reads as the rest of the line above with the
// severity the compiler gives it: an error, and a warning after an empty line.
// Driven by inputs/continued_line_severity.py over a scripted LSP session

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: python3 %S/inputs/continued_line_severity.py %lsp_dev %kals | %FileCheck %s
// CHECK: line 3: severity 1, SC520E, a newline ends a statement
// CHECK-NEXT: line 6: severity 2, SC268W, expression result unused
// CHECK-NEXT: clean shutdown: yes
