// A Kairo TU's compile unit in its debug info: named after its .k file,
// DW_LANG_C11 (a debugger reads the unit as written, not as C++), produced by
// `kairo <version>`, at -O0 and -O2. The runtime's C units are named after
// their .c files. With the debug-info pass off the unit is C++ again; its
// name stays the .k file.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: dwarfdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -g -O0 -c -o %t.d/o0.o --cache-dir %t.d/c
// RUN: %dwarfdump --debug-info %t.d/o0.o | %FileCheck %s
// RUN: %kairo %s -g -O2 -c -o %t.d/o2.o --cache-dir %t.d/c
// RUN: %dwarfdump --debug-info %t.d/o2.o | %FileCheck %s
// CHECK:      DW_TAG_compile_unit
// CHECK-NEXT:   DW_AT_producer ("clang LLVM (kairo {{[^ )]+}})")
// CHECK-NEXT:   DW_AT_language (DW_LANG_C11)
// CHECK-NEXT:   DW_AT_name ("{{.*}}debug_info_compile_unit.k")
// CHECK-NOT:  DW_LANG_C_plus_plus
//
// RUN: %kairo %s -g -O0 -o %t.d/exe --cache-dir %t.d/c
// RUN: %dwarfdump --debug-info %t.d/exe | %FileCheck %s --check-prefix=EXE
// EXE-NOT:    <stdin>
// EXE:        DW_AT_name ("{{.*}}rt/heap.c")
// EXE-NOT:    <stdin>
//
// RUN: %kairo %s -g -O0 -c -o %t.d/off.o --cache-dir %t.d/c --disable-kairo-pass=debug-names
// RUN: %dwarfdump --debug-info %t.d/off.o | %FileCheck %s --check-prefix=OFF
// OFF:        DW_TAG_compile_unit
// OFF-NEXT:     DW_AT_producer ("clang version
// OFF-NEXT:     DW_AT_language (DW_LANG_C_plus_plus_14)
// OFF-NEXT:     DW_AT_name ("{{.*}}debug_info_compile_unit.k")
