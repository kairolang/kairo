// RUN: rm -rf %t.exe
// RUN: %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: %t.exe skip | %FileCheck %s --check-prefix=BASE
// RUN: if grep -qw avx2 /proc/cpuinfo; then %t.exe | %FileCheck %s --check-prefixes=BASE,LINE; fi
// RUN: if command -v qemu-x86_64 > /dev/null; then qemu-x86_64 -cpu Westmere %t.exe skip | %FileCheck %s --check-prefix=BASE; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell, run-x86_64-linux-musl
//
// Files with `@set_file_target` lines in a baseline build. Their objects
// define only their own functions at the line's level: a baseline body they
// call (`base::sum4`) is defined at the compile line's level, so a CPU
// without the line's features runs every path that does not enter a line
// file's own function. A function value is the same everywhere.

import self::avx_line
import self::base
import std::ctypes::c_char
import std::io

// A second argument says the CPU lacks `avx2` (as a program's own dispatch
// would check before its `unsafe` calls).
fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    var a: [f32; 4] = [1.0, 2.0, 3.0, 4.0]
    // BASE: sum 10
    io::println(f"sum {base::sum4(&a)}")
    if argc > 1 {
        return 0
    }

    // LINE-NEXT: summed 10
    io::println(f"summed {unsafe avx_line::summed()}")
    // LINE-NEXT: same true
    io::println(f"same {base::pick() == unsafe avx_line::pick_line()}")
    // LINE-NEXT: wide true
    io::println(f"wide {unsafe avx_line::same_wide()}")
    // LINE-NEXT: value 12
    io::println(f"value {unsafe avx_line::through_value()}")
    return 0
}
