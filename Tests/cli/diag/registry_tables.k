// The diagnostic registry's tables, as gen.py diag writes them for three codes: rows
// sorted by DiagID, a text several codes share held once, and bytes C could misread
// (a quote, a trigraph, UTF-8 before a digit) kept as they are
ffi "c++" import "RegistryData.hh"

import std::io

fn text(i: u32) -> string {
    const from = kairo::registry::start(i) as usize
    const to   = kairo::registry::start(i + 1) as usize
    unsafe {
        return string((kairo::registry::text() + from) as *const u8, to - from)
    }
}

fn main() -> i32 {
    var sorted = true
    for var row: u32 = 0; row < kairo::registry::count(); ++row {
        const kind = kairo::registry::word(row, 1)
        sorted = sorted && (row == 0 || kairo::registry::word(row - 1, 0) < kairo::registry::word(row, 0))
        std::io::println(f"{kind & 0xFFFF}/{(kind >> 16) & 0xFF}/{kind >> 24} [{text(kairo::registry::word(row, 2))}] [{text(kairo::registry::word(row, 3))}] [{text(kairo::registry::word(row, 4))}]")
    }

    std::io::println(f"sorted {sorted}, one text {kairo::registry::word(0, 3) == kairo::registry::word(1, 3)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/../../../Scripts/gen.py diag %S/inputs/registry_tables --output=%t.d/Registry.k --data-output=%t.d/data.c
// RUN: %kairo %s %t.d/data.c -I %S/../../../Compiler/Native --cxx-include %S/../../../Compiler/Native -o %t.d/a.exe --cache-dir %t.d/c
// RUN: %t.d/a.exe | %FileCheck %s
// CHECK-DAG: 1/0/6 [a "quoted" brief??/] [one-group] [Shared text.
// CHECK-DAG: 1/0/5 [a "quoted" brief??/] [one-group] [1 digit first]
// CHECK-DAG: 12/9/1 [other brief] [one-group] [Shared text.
// CHECK-DAG: Second line: é]
// CHECK: sorted true, one text true
