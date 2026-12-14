// RUN: rm -rf %t.exe %t.d && mkdir -p %t.d
// RUN: %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline --emit=llvm-ir --cache-dir %t.d/ir
// RUN: cat %t.d/ir/*line.ll | %FileCheck %s --check-prefix=LINE
// RUN: %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: %t.exe skip | %FileCheck %s --check-prefix=BASE
// RUN: if grep -qw avx2 /proc/cpuinfo; then %t.exe | %FileCheck %s --check-prefixes=BASE,OUT; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell, run-x86_64-linux-musl
//
// A `@set_file_target` file using instances of other modules' generics
// homed elsewhere: its line object keeps their bodies only to inline at the
// line's level, and an out-of-line call binds to the home's copy.

import self::base
import self::line
import std::ctypes::c_char
import std::io

// The line file's own 256-bit instance is a tagged copy in a group of its
// tagged name (a bare `comdat`): one under the untagged name could lose to
// the companion's.
// LINE: define {{.*}}@_ZN4base4keep{{[^(]*}}.kl.avx({{.*}}) {{.*}} comdat {{.*}}{
// LINE-NOT: define {{(dso_local )?}}{{.*}}__builtin_ctz

fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    // BASE: base 3
    io::println(f"base {__builtin_ctz(8 as usize)}")
    if argc > 1 {
        return 0
    }

    // OUT-NEXT: low 3
    io::println(f"low {unsafe line::low_bit(8)}")
    // OUT-NEXT: wide 3
    io::println(f"wide {unsafe line::wide_sum()}")
    // OUT-NEXT: keep 1
    io::println(f"keep {unsafe line::wide_keep()}")
    var v = base::same(base::wide_first())
    return (v - 2.0) as i32
}
