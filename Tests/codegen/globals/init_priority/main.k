// `@init_priority(N)` runs a global's initializer ahead of every program
// global with a larger N or none, across files: lower N first, then the
// globals without the attribute in source order. Here main.k's 450 runs
// first, late.k's 500 next, then early, late's `rest` and main's `plain`
// in source order.

ffi "c" import "stdio.h"

import self::early
import self::late

fn note(which: i32) -> i32 {
    printf("main %d\n", which)
    return which
}

var plain: i32 = note(1)

@init_priority(450)
var first: i32 = note(450)

fn main() -> i32 {
    return plain + first + late::table + late::rest + early::seen - 953
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/host
// RUN: %t.exe | %FileCheck %s --check-prefix=ORDER
// ORDER:      main 450
// ORDER-NEXT: late 500
// ORDER-NEXT: early
// ORDER-NEXT: late 1
// ORDER-NEXT: main 1
//
// The IR: the global's initializer has an llvm.global_ctors entry of its
// own at N, beside the file's default one.
// RUN: %kairo %s -O0 --emit=llvm-ir --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IRLATE < %t.d/ir/late.ll
// IRLATE: @llvm.global_ctors = appending global [2 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @{{[^,]+}}, ptr null }, { i32, ptr, ptr } { i32 500,
//
// ELF - .init_array.500 beside the default .init_array.
// RUN: %objdump -h %t.d/host/late.o | %FileCheck %s --check-prefix=ELF
// ELF-DAG: {{ \.init_array\.500 }}
// ELF-DAG: {{ \.init_array }}
//
// MinGW: .ctors.N with N = 65535 - priority.
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s -O0 --target=x86_64-w64-windows-gnu -o %t.d/mingw.exe --cache-dir %t.d/mingw %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %objdump -h %t.d/mingw/late.o | %FileCheck %s --check-prefix=MINGW %}
// RUN: %if sysroot-x86_64-windows-gnu && wine %{ %wine %t.d/mingw.exe | %FileCheck %s --check-prefix=ORDER %}
// MINGW: {{ \.ctors\.65035 }}
//
// MSVC - .CRT$XCT00500, between the CRT's library segment and the user's.
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s -O0 --target=x86_64-pc-windows-msvc -o %t.d/msvc.exe --cache-dir %t.d/msvc %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %objdump -h %t.d/msvc/late.o | %FileCheck %s --check-prefix=MSVC %}
// RUN: %if sysroot-x86_64-windows-msvc && wine %{ %wine %t.d/msvc.exe | %FileCheck %s --check-prefix=ORDER %}
// MSVC: .CRT$XCT00500
