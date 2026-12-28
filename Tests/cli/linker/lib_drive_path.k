// A path given to -l can start with a Windows drive. Its colon is part of the
// path: it does not end a kind, as the one in static:foo does.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --target=x86_64-windows-msvc --print-ld-args -l C:/x/foo.lib -l static:C:/x/bar.lib 2>&1 | %FileCheck %s --check-prefix=MSVC %}
// MSVC: {{ }}C:/x/foo.lib C:/x/bar.lib{{ }}
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --target=arm64-apple-macosx --print-ld-args -l C:/x/libfoo.a -l static:C:/x/libbar.a 2>&1 | %FileCheck %s --check-prefix=MACHO %}
// MACHO: {{ }}C:/x/libfoo.a C:/x/libbar.a{{ }}
