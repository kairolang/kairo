// sys::text is a line file, and the headers it includes declare
// std::exception. For x86_64-windows-msvc that class's vftable is an alias
// that keys the group of a private table. The line object leaves the vftable
// to its companion. Its group must go with it, or the line object holds a
// group whose key is only declared, which codegen refuses on COFF.
import sys::error::*
import sys::osthread

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-windows-msvc
// RUN: rm -rf %t.sys %t.obj
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --target=x86_64-windows-msvc --sys-dir %t.sys -c %s -o %t.obj
// RUN: test -s %t.obj
