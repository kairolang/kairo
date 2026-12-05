// A character literal a macro expansion carries is that literal (macros.mdx:
// a macro expands to its tokens), from a macro body and as a macro argument,
// with the escapes and non-ASCII characters primitives.mdx lists. Its token's
// range is the invocation (`L!`), so codegen reads the literal's text where
// it was written, never the invocation's bytes (CL001E "failure when lexing
// a character literal" from the backend).
import std::io

macro L! { 'q' }
macro NUL! { '\x00' }
macro QUOTE! { '\'' }
macro HAN! { '漢' }
macro pass!(v) { v }
macro mk!(T, v) { (v as T) }
macro nested! { pass!('z') }
macro S! { "a\t\"b\x41" }

fn main() -> i32 {
    var a = L!
    var b = NUL!
    var c = QUOTE!
    var d = HAN!
    var e = pass!('\n')
    var f = mk!(char, '\x00')
    var g = mk!(char, '\u00e9')
    var h = nested!
    var s = S!
    io::println(f"{a as u32} {b as u32} {c as u32} {d as u32} {e as u32} {f as u32} {g as u32} {h as u32} {s.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK: 113 0 39 28450 10 0 233 122 5
