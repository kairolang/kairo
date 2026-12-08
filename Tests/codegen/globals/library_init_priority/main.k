// Inside the libraries, `@init_priority(N)` below the libraries' default
// (400) runs a library global before every other library global: the
// table the rest of a library reads. reader is imported first, so in
// source order it runs first; table's 300 runs it ahead.

ffi "c" import "stdio.h"

import os::reader
import os::table

fn main() -> i32 {
    printf("table=%d reader=%d\n", table::table_seen, reader::reader_seen)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe
// -O0, so no initializer is folded into a constant and both really run.
// RUN: %kairo %s --os-dir=%S/lib_root -O0 -o %t.exe --cache-dir %t.d/host
// RUN: %t.exe | %FileCheck %s --check-prefix=ORDER
// ORDER: table=1 reader=2
//
// The table's entry at 300, the rest of its TU's (none) and reader's at 400.
// RUN: %kairo %s --os-dir=%S/lib_root -O0 --emit=llvm-ir --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IRTABLE < %t.d/ir/kairo/os/table.ll
// RUN: %FileCheck %s --check-prefix=IRREADER < %t.d/ir/kairo/os/reader.ll
// IRTABLE: { i32 300,
// IRREADER: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 400,
