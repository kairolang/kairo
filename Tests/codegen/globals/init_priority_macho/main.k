// Mach-O keeps no initializer priority across objects: its static
// constructors run in link order. So on Mach-O every object's initializers
// are rows {priority, function} of one table section, and one function the
// object's only constructor, shared by all objects, runs the rows of the
// whole link lowest priority first, equal priorities in link order. The
// same order the ELF test (init_priority) runs: 450, 500, then the rest in
// source order.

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
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 --target=aarch64-apple-macos --emit=llvm-ir --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IRMAIN < %t.d/ir/main.ll
// RUN: %FileCheck %s --check-prefix=IREARLY < %t.d/ir/early.ll
// RUN: %FileCheck %s --check-prefix=IRLATE < %t.d/ir/late.ll
//
// Each TU's constructors move into the table, in the order clang wrote them
// (the priority ones last); the runner is the only llvm.global_ctors entry.
// IRMAIN: @__kairo_init_table = internal global [2 x { i32, ptr }] [{ i32, ptr } { i32 65535, ptr @{{[^,]+}} }, { i32, ptr } { i32 450, ptr @{{[^ ]+}} }], section "__DATA,__kairo_init,regular,no_dead_strip"
// IRMAIN: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @__kairo_run_inits, ptr null }]
// IRMAIN: define linkonce_odr hidden void @__kairo_run_inits()
// IREARLY: @__kairo_init_table = internal global [1 x { i32, ptr }] [{ i32, ptr } { i32 65535, ptr @{{[^ ]+}} }], section "__DATA,__kairo_init,regular,no_dead_strip"
// IREARLY: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @__kairo_run_inits, ptr null }]
// IRLATE: @__kairo_init_table = internal global [2 x { i32, ptr }] [{ i32, ptr } { i32 65535, ptr @{{[^,]+}} }, { i32, ptr } { i32 500, ptr @{{[^ ]+}} }], section "__DATA,__kairo_init,regular,no_dead_strip"
// IRLATE: @llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @__kairo_run_inits, ptr null }]
//
// The objects: the table section beside one constructor pointer each.
// RUN: %kairo %s -O0 --target=aarch64-apple-macos -c --cache-dir %t.d/obj
// RUN: %objdump --macho --section-headers %t.d/obj/main.o | %FileCheck %s --check-prefix=OBJMAIN
// RUN: %objdump --macho --section-headers %t.d/obj/early.o | %FileCheck %s --check-prefix=OBJEARLY
// OBJMAIN: __kairo_init 00000020
// OBJMAIN: __mod_init_func 00000008
// OBJEARLY: __kairo_init 00000010
// OBJEARLY: __mod_init_func 00000008
//
// The same on x86-64.
// RUN: %kairo %s -O0 --target=x86_64-apple-macos --emit=llvm-ir --cache-dir %t.d/x86
// RUN: %FileCheck %s --check-prefix=IRMAIN < %t.d/x86/main.ll
//
// The first link order (early, late, main) runs 450, 500, then the rest;
// run by macOS CI through init_priority/main.k.
//
// Other targets keep llvm.global_ctors and their linker's priority.
// RUN: %if !host-darwin %{ %kairo %s -O0 --emit=llvm-ir --cache-dir %t.d/host %}
// RUN: %if !host-darwin %{ %FileCheck %s --check-prefix=IRHOST < %t.d/host/late.ll %}
// IRHOST-NOT: __kairo_init_table
// IRHOST: @llvm.global_ctors = appending global [2 x { i32, ptr, ptr }]
// REQUIRES: llvm-objdump
