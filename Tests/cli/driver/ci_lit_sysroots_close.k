// The script that unpacks the sysroots for CI removes the archive only when nothing holds it any more:
// the zstd tool has ended, or the file that the zstandard module read is closed. A tool that fails
// after its last byte fails the step

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/inputs/ci_lit_sysroots_close.py %t > %t/out.txt
// RUN: %FileCheck %s --input-file=%t/out.txt
// RUN: %if !system-windows %{ %FileCheck %s --check-prefix=TOOL --input-file=%t/out.txt %}
// CHECK: module: hello, free at the removal
// TOOL: tool: hello, free at the removal
// TOOL: failing: refused: ::error::zstd failed on roots.tar.zst
