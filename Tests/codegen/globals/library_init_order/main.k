// A library global's dynamic initializer runs before a user global's, so a
// user initializer that reads library state sees it built. lib_root stands
// in for the os library; user_reader.k is a user module whose global reads
// it. Unordered, these two imports link user_reader.o ahead of probe.o,
// so a compiler that imposes no order fails the run check.
// The library TUs' constructors get priority 400 (clang's default is
// 65535), which ELF, wasm, MinGW and MSVC sort ahead of the default whatever
// the link order; Mach-O has no priority across objects, so the link puts
// every library object ahead of the user ones.

ffi "c" import "stdio.h"

import os::probe
import self::user_reader

fn main() -> i32 {
    printf("lib=%d user=%d\n", probe::lib_seen, user_reader::user_seen)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe
// -O0, so no initializer is folded into a constant and both really run.
// RUN: %kairo %s --os-dir=%S/lib_root -O0 -o %t.exe --cache-dir %t.d/host
// RUN: %t.exe | %FileCheck %s --check-prefix=ORDER
// ORDER: lib=1 user=2
//
// The priority in each TU's IR.
// RUN: %kairo %s --os-dir=%S/lib_root -O0 --emit=llvm-ir --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IRLIB < %t.d/ir/kairo/os/probe.ll
// RUN: %FileCheck %s --check-prefix=IRUSER < %t.d/ir/user_reader.ll
// IRLIB: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 400,
// IRUSER: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535,
//
// ELF: the library constructor in .init_array.400, the user's in .init_array.
// RUN: %objdump -h %t.d/host/kairo/os/probe.o | %FileCheck %s --check-prefix=ELFLIB
// RUN: %objdump -h %t.d/host/user_reader.o | %FileCheck %s --check-prefix=ELFUSER
// ELFLIB: {{ \.init_array\.400 }}
// ELFUSER-NOT: .init_array.
// ELFUSER: {{ \.init_array }}
//
// Link order: library objects first, the user module after them.
// RUN: %kairo %s --os-dir=%S/lib_root -o %t.d/order.exe --print-ld-args | tr ' ' '\n' | %FileCheck %s --check-prefix=LINK
// LINK: {{/kairo/os/probe\.o$}}
// LINK: {{/user_reader\.o$}}
//
// MinGW: .ctors.N with N = 65535 - priority; run under Wine where it is.
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --os-dir=%S/lib_root -O0 --target=x86_64-w64-windows-gnu -o %t.d/mingw.exe --cache-dir %t.d/mingw %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %objdump -h %t.d/mingw/kairo/os/probe.o | %FileCheck %s --check-prefix=MINGWLIB %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %objdump -h %t.d/mingw/user_reader.o | %FileCheck %s --check-prefix=MINGWUSER %}
// RUN: %if sysroot-x86_64-windows-gnu && wine %{ %wine %t.d/mingw.exe | %FileCheck %s --check-prefix=ORDER %}
// MINGWLIB: {{ \.ctors\.65135 }}
// MINGWUSER-NOT: .ctors.
// MINGWUSER: {{ \.ctors }}
//
// MSVC: priority 400 is the CRT's library segment, .CRT$XCL, ahead of the
// user segment .CRT$XCU.
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --os-dir=%S/lib_root -O0 --target=x86_64-pc-windows-msvc -o %t.d/msvc.exe --cache-dir %t.d/msvc %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %objdump -h %t.d/msvc/kairo/os/probe.o | %FileCheck %s --check-prefix=MSVCLIB %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %objdump -h %t.d/msvc/user_reader.o | %FileCheck %s --check-prefix=MSVCUSER %}
// RUN: %if sysroot-x86_64-windows-msvc && wine %{ %wine %t.d/msvc.exe | %FileCheck %s --check-prefix=ORDER %}
// MSVCLIB: .CRT$XCL
// MSVCUSER-NOT: .CRT$XCL
// MSVCUSER: .CRT$XCU
//
// Mach-O: one __mod_init_func run in link order, so the order is the link's.
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --os-dir=%S/lib_root --target=arm64-apple-macosx -o %t.d/mac --print-ld-args | tr ' ' '\n' | %FileCheck %s --check-prefix=LINK %}
