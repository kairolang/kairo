// `b"..."`, a list literal at a `[const X;]` and a pack of const elements
// build the `Slice<const T>` specialization, so Sema binds the constructor
// that specialization declares, as clang does. A module under a library root
// (std, os or sys) and the main file bind it the same way: the agreement pass
// is silent in all four, and the program computes the sizes.
//
// inputs/const_slice_lib_root/probe.k is copied under each scratch root and
// imported by a main file that names the root.

fn width(const s: [const i32;]) -> usize {
    return s.size()
}

fn count(...xs: i32) -> usize {
    return xs.size()
}

fn main() -> i32 {
    const nl: [const u8;]  = b"\n\n"
    const xs: [const i32;] = [1, 2, 3]
    if nl.size() * 1000 + xs.size() * 100 + width([4, 5]) * 10 + count(1, 2, 3) != 2323 {
        return 1
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: shell
// RUN: rm -rf %t.d && mkdir -p %t.d/std %t.d/os %t.d/sys
// RUN: cp %S/inputs/const_slice_lib_root/probe.k %t.d/std/probe.k
// RUN: cp %S/inputs/const_slice_lib_root/probe.k %t.d/os/probe.k
// RUN: cp %S/inputs/const_slice_lib_root/probe.k %t.d/sys/probe.k
// RUN: sed 's/ROOT/std/' %S/inputs/const_slice_lib_root/main.k > %t.d/main_std.k
// RUN: sed 's/ROOT/os/' %S/inputs/const_slice_lib_root/main.k > %t.d/main_os.k
// RUN: sed 's/ROOT/sys/' %S/inputs/const_slice_lib_root/main.k > %t.d/main_sys.k
//
// The main file.
// RUN: rm -f %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d/c0 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=I012W
// RUN: %t.exe
//
// A module under --std-dir, --os-dir and --sys-dir.
// RUN: rm -f %t.exe
// RUN: %kairo -fsema-agreement --std-dir=%t.d/std %t.d/main_std.k -o %t.exe --cache-dir %t.d/c1 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=I012W
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo -fsema-agreement --os-dir=%t.d/os %t.d/main_os.k -o %t.exe --cache-dir %t.d/c2 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=I012W
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo -fsema-agreement --sys-dir=%t.d/sys %t.d/main_sys.k -o %t.exe --cache-dir %t.d/c3 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=I012W
// RUN: %t.exe
