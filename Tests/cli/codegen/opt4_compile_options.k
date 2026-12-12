// -O4's compile flags beside full LTO, on every compile line:
// -fstrict-vtable-pointers (a vptr loaded once holds until the storage is
// reused), -fwhole-program-vtables and -fvirtual-function-elimination (only
// with full LTO: they need every vtable in one module), and -fno-plt on ELF
// (a call into a shared library goes through its GOT slot). -fplt keeps
// the PLT; -O3 adds none of them.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --target=x86_64-linux-musl -O4 --print-clang-args | %FileCheck %s --check-prefix=O4
// O4-DAG: -fstrict-vtable-pointers
// O4-DAG: -fwhole-program-vtables
// O4-DAG: -fvirtual-function-elimination
// O4-DAG: -fno-plt
// O4-DAG: -flto=full

// Thin LTO: no whole-program vtables.
// RUN: %kairo %s --target=x86_64-linux-musl -O4 --lto=thin --print-clang-args | %FileCheck %s --check-prefix=THIN
// THIN-NOT: -fwhole-program-vtables
// THIN-NOT: -fvirtual-function-elimination
// THIN:     -fstrict-vtable-pointers
// THIN-NOT: -fwhole-program-vtables

// RUN: %kairo %s --target=x86_64-linux-musl -O4 -fplt --print-clang-args | %FileCheck %s --check-prefix=PLT
// PLT-NOT: -fno-plt
// PLT:     -fstrict-vtable-pointers
// PLT-NOT: -fno-plt

// Not ELF: no -fno-plt, and no LTO, so no whole-program vtables.
// RUN: %kairo %s --target=x86_64-windows-gnu -O4 --print-clang-args | %FileCheck %s --check-prefix=COFF
// COFF-NOT: -fno-plt
// COFF-NOT: -fwhole-program-vtables
// COFF:     -fstrict-vtable-pointers
// COFF-NOT: -fno-plt
// COFF-NOT: -fwhole-program-vtables

// RUN: %kairo %s --target=x86_64-linux-musl -O3 --print-clang-args | %FileCheck %s --check-prefix=O3
// O3-NOT: -fstrict-vtable-pointers
// O3-NOT: -fwhole-program-vtables
// O3-NOT: -fno-plt
