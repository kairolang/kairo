// RUN: rm -rf %t.exe
// RUN: %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: %t.exe skip | %FileCheck %s --check-prefix=BASE
// RUN: if grep -qw avx2 /proc/cpuinfo; then %t.exe | %FileCheck %s --check-prefixes=BASE,LINE; fi
// RUN: if command -v qemu-x86_64 > /dev/null; then qemu-x86_64 -cpu Westmere %t.exe skip | %FileCheck %s --check-prefix=BASE; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell, run-x86_64-linux-musl
//
// A baseline importer of a `@set_file_target` file's `inline` function whose
// body names a header function only the line's level declares. The importer
// is built at the compile line's level, where that header function does not
// exist, so it calls the line object's one copy instead of building its own.

import self::line
import std::ctypes::c_char
import std::io

// A second argument says the CPU lacks `avx2` (as a program's own dispatch
// would check before its `unsafe` calls).
fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    // BASE: start
    io::println("start")
    if argc > 1 {
        return 0
    }

    // LINE-NEXT: twice 42
    io::println(f"twice {unsafe line::twice(21.0)}")
    // LINE-NEXT: four 84
    io::println(f"four {unsafe line::four_times(21.0)}")
    return 0
}
