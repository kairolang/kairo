// A C header replaced on disk while a compile reads it: clang and the
// compiler each read the file once, and a replace between the two reads
// hands them different bytes. The compile either sees one version
// throughout or reports the change as I102F; clang's offsets into the
// version it read are never used against the other one, which would be
// an internal compiler error. That holds for the declarations imported
// from the header and for clang's own diagnostics located in it (the
// second run: the long version ends in an error clang reports as it parses).
//
// The window between the two reads cannot be hit on purpose, so the
// driver runs many compiles while another thread swaps the header
// between a long and a short version; every run is checked.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.err.d
// RUN: python3 %S/inputs/header_rewrite_stress.py %t.d 20 plain -- %kairo | %FileCheck %s
// CHECK: still: exit=0
// CHECK-NOT: error
// CHECK: rewritten: runs=20 bad=0

// RUN: python3 %S/inputs/header_rewrite_stress.py %t.err.d 12 err -- %kairo | %FileCheck %s --check-prefix=ERR
// ERR: still: exit=1 header-error=yes
// ERR: rewritten: runs=12 bad=0
