// Every object of a program can carry the same weak default (the runtime's
// stack-limit hook is one): an MSVC-target link takes the duplicates as an
// ELF or MinGW link does, keeping one, rather than refusing the name.

ffi "c" {
    fn weak_dup_a() -> i32
    fn weak_dup_b() -> i32
}

fn main() -> i32 {
    return weak_dup_a() + weak_dup_b()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: %kairo %s --target=x86_64-pc-windows-msvc --print-ld-args | %FileCheck %s --check-prefix=ARGS
// ARGS: lld-link{{.*}} -lld-allow-duplicate-weak{{( |$)}}
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/inputs/weak_dup_a.c %S/inputs/weak_dup_b.c --target=x86_64-pc-windows-msvc -o %t.exe
// RUN: test -s %t.exe
