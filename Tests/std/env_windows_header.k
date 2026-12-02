// Lib/std/env.h on Windows declares only the kernel32 calls std::env makes
// (GetModuleFileNameW, WideCharToMultiByte), not <windows.h>, so a module
// that imports the header, std::env itself included, does not get the rest of
// Win32 in its scope. With the PROBE macro defined, GetLastError, which
// <windows.h> declares and env.h does not, is undeclared here. Without it the
// module, which also defines min, max, near, far and POINT of its own, builds
// for Windows.

ffi "c" import "../../Lib/std/env.h"

import std::env

struct POINT {
    var x: i32
    var y: i32
}

fn min(a: i32, b: i32) -> i32 {
    if a < b {
        return a
    }

    return b
}

fn max(a: i32, b: i32) -> i32 {
    if a > b {
        return a
    }

    return b
}

fn near(a: i32) -> i32 {
    return a
}

fn far(a: i32) -> i32 {
    return a
}

fn main() -> i32 {
    eval if defined!(PROBE) {
        return GetLastError() as i32
    }

    var p: POINT
    p.x = min(1, 2)
    p.y = max(1, 2)
    var n: usize = 0
    unsafe {
        var unsafe *raw = kstd_exe_path(unsafe &n)
        if n != 0 {
            free(raw)
        }
    }

    if env::exe_path().size() == 0 {
        return 1
    }

    return p.x + p.y - 3 + near(0) + far(0)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: { %kairo --type-check-only --target x86_64-windows-gnu -DPROBE %s 2>&1 || true; } | %FileCheck %s --check-prefix=PROBE
// PROBE: env_windows_header.k:44:16: error [R020E]: use of undeclared identifier 'GetLastError'
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.o
// RUN: { %kairo -c --target x86_64-windows-gnu %s -o %t.o --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=OBJ --allow-empty
// OBJ-NOT: {{error|warning}}
// RUN: test -s %t.o
