// Globals initialize in source order across modules: a depth-first walk
// from this file, each module after the modules it imports, a module's
// imports in the order it writes them, and inside a file the written
// order. zeta is imported before alpha, so zeta and its import base run
// first, then alpha's leaf, then alpha, then this file's globals.
// Sorting by name or by when the compiler met each file gives another
// order. The link lists the objects in that order, the order Mach-O runs
// them in; MinGW's CRT runs one priority's constructors last object
// first, so there the link is reversed.

ffi "c" import "stdio.h"

import self::zeta
import self::alpha

fn note(which: i32) -> i32 {
    printf("main %d zeta=%d alpha=%d\n", which, zeta::seen, alpha::seen)
    return 1
}

var first: i32  = note(1)
var second: i32 = note(2)

fn main() -> i32 {
    return first + second - 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe
// -O0, so no initializer is folded into a constant and each really runs.
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/host
// RUN: %t.exe | %FileCheck %s --check-prefix=ORDER
// ORDER:      base
// ORDER-NEXT: zeta base=1
// ORDER-NEXT: leaf
// ORDER-NEXT: alpha base=1 leaf=1
// ORDER-NEXT: main 1 zeta=1 alpha=1
// ORDER-NEXT: main 2 zeta=1 alpha=1
//
// The program's objects link in the same order.
// RUN: %kairo %s -O0 -o %t.d/order.exe --cache-dir %t.d/host --print-ld-args | tr ' ' '\n' | grep -E '/(base|zeta|leaf|alpha|main)[^/]*\.o$' | %FileCheck %s --check-prefix=LINK
// LINK:      {{/base[^/]*\.o$}}
// LINK-NEXT: {{/zeta[^/]*\.o$}}
// LINK-NEXT: {{/leaf[^/]*\.o$}}
// LINK-NEXT: {{/alpha[^/]*\.o$}}
// LINK-NEXT: {{/main[^/]*\.o$}}
//
// MinGW: the same order at run time, from the reversed link.
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s -O0 --target=x86_64-w64-windows-gnu -o %t.d/mingw.exe --cache-dir %t.d/mingw --print-ld-args | tr ' ' '\n' | grep -E '/(base|zeta|leaf|alpha|main)[^/]*\.o(bj)?$' | %FileCheck %s --check-prefix=MINGWLINK %}
// RUN: %if sysroot-x86_64-windows-gnu && wine %{ %kairo %s -O0 --target=x86_64-w64-windows-gnu -o %t.d/mingw.exe --cache-dir %t.d/mingw %}
// RUN: %if sysroot-x86_64-windows-gnu && wine %{ %wine %t.d/mingw.exe | %FileCheck %s --check-prefix=ORDER %}
// MINGWLINK:      {{/main[^/]*\.o(bj)?$}}
// MINGWLINK-NEXT: {{/alpha[^/]*\.o(bj)?$}}
// MINGWLINK-NEXT: {{/leaf[^/]*\.o(bj)?$}}
// MINGWLINK-NEXT: {{/zeta[^/]*\.o(bj)?$}}
// MINGWLINK-NEXT: {{/base[^/]*\.o(bj)?$}}
//
// MSVC: one priority's constructors run in link order.
// RUN: %if sysroot-x86_64-windows-msvc && wine %{ %kairo %s -O0 --target=x86_64-pc-windows-msvc -o %t.d/msvc.exe --cache-dir %t.d/msvc %}
// RUN: %if sysroot-x86_64-windows-msvc && wine %{ %wine %t.d/msvc.exe | %FileCheck %s --check-prefix=ORDER %}
//
// Mach-O: the link order is the run order.
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx -o %t.d/mac --print-ld-args | tr ' ' '\n' | grep -E '/(base|zeta|leaf|alpha|main)[^/]*\.o$' | %FileCheck %s --check-prefix=LINK %}
