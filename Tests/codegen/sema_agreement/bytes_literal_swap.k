// A byte string at a [const u8;] binding is lowered to a call of Slice's
// constructor. The agreement pass must compare that call like any other:
// --test-sema-agreement-swap=Slice:size tells it Sema bound every call of
// Slice to size, so the call has to be reported at the literal.
//
// The pass counts this call as unchecked in a file whose stream holds the
// Slice declarations itself (the entry file, a module found through -I),
// and reports nothing.

fn count() -> usize {
    const nl: [const u8;] = b"\n"
    return nl.size()
}

fn main() -> i32 {
    return count() as i32 - 1
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d --test-sema-agreement-swap=Slice:size 2>&1 || true; } | %FileCheck %s
// CHECK: bytes_literal_swap.k:11:{{[0-9]+}}: warning [I012W]: internal: clang resolved this call to '{{.*}}Slice<const unsigned char>::Slice({{.*}})', but Kairo's Sema chose 'size'
