// --remap-path-prefix rewrites every file name the program itself carries:
// the panic site table, the unwrap! crash message and file!. Nothing in the
// executable keeps the source directory.

import std::io

class Bad {
    var code: i32
}

fn may(x: i32) panic(Bad) -> i32 {
    if x > 2 {
        panic Bad { code: x }
    }

    return x
}

fn main() -> i32 {
    io::println(file!)
    try {
        var v = may(5)
        io::println(f"{v}")
    } catch e: Bad {
        io::println(f"caught {e.code}")
    }

    var p: *i32? = &null
    return *unwrap!(p)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --remap-path-prefix=%S=REMAP
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OUT --implicit-check-not=%S
// RUN: %FileCheck %s --check-prefix=BIN --implicit-check-not=%S --dump-input=never < %t.exe
// OUT: REMAP/remap_path_prefix_panic.k
// OUT-NEXT: caught 5
// OUT-NEXT: unwrap!(p) on null at REMAP/remap_path_prefix_panic.k:{{[0-9]+}}:{{[0-9]+}}
// BIN: REMAP/remap_path_prefix_panic.k
