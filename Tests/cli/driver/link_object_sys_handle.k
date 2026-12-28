// A file that uses sys::handle, sys::cold and sys::error is compiled with -c and
// linked by a second command: the Kairo library that the link takes holds the
// functions of these modules. std::io reaches none of them on a hosted target,
// so only the library's own entry brings them in

import std::println
import sys::cold
import sys::error::*
import sys::handle

fn main() -> i32 {
    var buf: [u8; 16]

    var n = try handle::read(handle::stdin(), &buf) catch => crash!("no input")
    println(f"read {n}")

    try {
        cold::fail_fs(2)
    } catch e: NotFound {
        println(f"cold: not found, {e.code}")
    } catch {
        return 1
    }

    try {
        raise_io(IoError { kind: ErrorKind::NotFound, code: 2 })
    } catch e: NotFound {
        println(f"error: not found, {e.code}")
    } catch {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %s -c -o %t.d/k.o
// The first link builds the library, the second one reads it
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %t.d/k.o --kairo-lib -o %t.d/first.exe
// RUN: printf 'abc' | %t.d/first.exe | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %t.d/k.o --kairo-lib -o %t.d/second.exe
// RUN: printf 'abc' | %t.d/second.exe | %FileCheck %s
// RUN: %if kcc %{ env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/kc %kcc -c %s -o %t.d/kcc.o %}
// RUN: %if kcc %{ env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/kc %kcc %t.d/kcc.o -o %t.d/kcc.exe %}
// RUN: %if kcc %{ printf 'abc' | %t.d/kcc.exe | %FileCheck %s %}
// RUN: %if kcc %{ env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/kc %kcc %t.d/kcc.o -o %t.d/kcc2.exe %}
// RUN: %if kcc %{ printf 'abc' | %t.d/kcc2.exe | %FileCheck %s %}
// A tree without lib/sys is complete, and its library is std alone. The one
// cache folder keeps the libraries of both trees apart
// RUN: printf 'import std::println\n\nfn main() {\n    println("no sys")\n}\n' > %t.d/p.k
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo --sys-dir=%t.d/none %t.d/p.k -c -o %t.d/p.o
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo --sys-dir=%t.d/none %t.d/p.o --kairo-lib -o %t.d/p.exe
// RUN: %t.d/p.exe | %FileCheck %s --check-prefix=NOSYS
// RUN: %if kcc %{ env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kcc --sys-dir=%t.d/none %t.d/p.k -o %t.d/pk.exe %}
// RUN: %if kcc %{ %t.d/pk.exe | %FileCheck %s --check-prefix=NOSYS %}
// NOSYS: no sys
// CHECK: read 3
// CHECK-NEXT: cold: not found, 2
// CHECK-NEXT: error: not found, 2
