// A user's own <windows.h> import sees the whole header, not the lean subset
// os parses: ShellExecuteW (shellapi.h) and timeGetTime (mmsystem.h, in
// winmm) are declared next to os's Win32 layer and the program links.

import std::env
import os::*

ffi "c++" import "windows.h" as w

fn main() -> i32 {
    var h = unsafe w::ShellExecuteW(&null, &null, &null, &null, &null, 0)
    var t = unsafe w::timeGetTime()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t/leak.exe --cache-dir %t/c -lwinmm -lshell32
