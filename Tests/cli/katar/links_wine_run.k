// ktextract on Windows follows no link inside the destination, and replaces a
// file that is there. This program makes the links with the target's own
// calls, since a link made by the host is a plain folder to a Windows program;
// inputs/links_wine.py runs it, then ktextract, once per case.

import std::io
import sys::error::*
import sys::fs
import sys::os_str::*

fn link(target: [const u8;], at: [const u8;], is_dir: bool) panic(FsError!) {
    fs::symlink(OsStr::from_bytes(target), OsStr::from_bytes(at), is_dir)
}

fn main() -> i32 {
    try {
        link(b"..\\outside", b"dest\\out", true)
        link(b"real", b"dest\\in", true)
        link(b"nowhere", b"dest\\gone", true)
        link(b"..\\..\\outside\\f", b"dest\\l\\out", false)
        link(b"..\\real\\f", b"dest\\l\\in", false)
    } catch {
        io::println("the links could not be made")
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.d/sys
// RUN: %kairo --sys-dir %t.d/sys --target=x86_64-windows-gnu %s -o %t.d/links.exe --cache-dir %t.d/c
// RUN: %kairo --sys-dir %t.d/sys --target=x86_64-windows-gnu %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract.exe --cache-dir %t.d/c
// RUN: { python3 -I %S/inputs/links_wine.py %t.d %wine || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK-DAG: PASS out/f
// CHECK-DAG: PASS in/f
// CHECK-DAG: PASS gone/f
// CHECK-DAG: PASS l/out
// CHECK-DAG: PASS l/in
// CHECK-DAG: PASS real/f
// CHECK-DAG: PASS new/f
