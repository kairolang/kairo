// A COFF object has no linker-defined section bounds, so the panic site table
// is bracketed by two marker records: the sites go in `.kpsite$m`, one marker
// in `.kpsite$a` and one in `.kpsite$z`, and the linker orders grouped
// sections by the text after the `$`. Without them the lookup finds no site
// and a C++ host prints `site (null):0:0`.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo --target=x86_64-windows-gnu -c %S/inputs/panic_view/view.k -o %t.d/v.o
// RUN: %objdump -h %t.d/v.o | %FileCheck %s
// CHECK-DAG: .kpsite$a
// CHECK-DAG: .kpsite$m
// CHECK-DAG: .kpsite$z
