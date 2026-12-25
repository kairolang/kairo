// A module is a C++ namespace, and a header may open the same one and declare a
// function of the same name there. C++ picks between the two, whichever file
// of the program imports the header, so a caller in such a module has the
// effects of either. A header that opens other namespaces adds no function to
// this one's: the call runs the function it names, and the caller is const. Of
// several inputs the later ones' headers are not read yet when the first is
// compiled, so nothing says that none opens the namespace.

import self::inputs::shared_namespace::brought
import self::inputs::shared_namespace::literal
import self::inputs::shared_namespace::record
import self::inputs::shared_namespace::seen
import self::inputs::shared_namespace::versioned
import std::io::println

fn pick(x: i64) -> i32 {
    return 1
}

pub fn calls_own(x: i32) -> i32 {
    return pick(3)
}

fn main() -> i32 {
    seen::calls(1)
    seen::calls(1)
    println(f"seen {seen::taken()}")
    literal::calls(1)
    literal::calls(1)
    println(f"literal {seen::taken()}")
    record::calls(1)
    record::calls(1)
    println(f"record {seen::taken()}")
    versioned::calls(1)
    versioned::calls(1)
    println(f"versioned {seen::taken()}")
    brought::calls(1)
    brought::calls(1)
    println(f"brought {seen::taken()}")
    calls_own(1)
    println(f"own {seen::taken()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: cd %S && %kairo shared_namespace_run.k -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: cd %S && %kairo shared_namespace_run.k -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// RUN: cd %S && { %kairo shared_namespace_run.k -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=MARK
// RUN: cd %S && { %kairo shared_namespace_run.k inputs/shared_namespace/seen.k -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=SEVERAL --implicit-check-not="((const)) signed int calls_own("
// CHECK:      seen 2
// CHECK-NEXT: literal 2
// CHECK-NEXT: record 2
// CHECK-NEXT: versioned 2
// CHECK-NEXT: brought 2
// CHECK-NEXT: own 0
// MARK: __attribute{{(__)?}}((const)) signed int calls_own(
// SEVERAL: signed int calls_own(
