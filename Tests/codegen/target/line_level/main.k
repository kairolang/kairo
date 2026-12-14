// RUN: rm -rf %t.d %t.exe && mkdir -p %t.d
// RUN: %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe -v > %t.d/build.log 2>&1
// RUN: %FileCheck %s --check-prefix=LEVELS < %t.d/build.log
// RUN: test $(grep -c "HeaderSet: built .*level '+sse4.2'" %t.d/build.log) -eq 1
// RUN: if grep -qw avx2 /proc/cpuinfo; then %t.exe | %FileCheck %s --check-prefixes=LV,OUT; else %t.exe skip | %FileCheck %s --check-prefix=LV; fi
//
// RUN: env KAIRO_CACHE_DIR=%t.d/k KAIRO_NO_CACHE=0 %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.d/cold.exe --cache-dir %t.d/c --print-stats > %t.d/cold.log 2>&1
// RUN: %FileCheck %s --check-prefix=COLD < %t.d/cold.log
// RUN: env KAIRO_CACHE_DIR=%t.d/k KAIRO_NO_CACHE=0 %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.d/warm.exe --cache-dir %t.d/c --print-stats > %t.d/warm.log 2>&1
// RUN: %FileCheck %s --check-prefix=WARM < %t.d/warm.log
// RUN: cmp %t.d/cold.exe %t.d/warm.exe
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// Two files with distinct `@set_file_target` lines and a baseline file, in a
// baseline build. Each file's headers are parsed at its own level, one
// parse per level and header list: three levels here, and two files with
// the same line and the same header share one. A header's macros answer
// `defined!` at the importing file's level, and a header imported under
// `eval if defined!(__AVX2__)` in the avx2 file is read, so its types and
// functions are declared there. Built again against the same cache, every
// object is reused and the program is the same bytes.

ffi "c" import "level.h"

import self::avx_line
import self::sse_line
import self::sse_more
import std::ctypes::c_char
import std::io

// LEVELS-DAG: HeaderSet: built key={{[0-9]+}} header(s), level '', {{.*}} ok=true
// LEVELS-DAG: HeaderSet: built key={{[0-9]+}} header(s), level '+avx2', {{.*}} ok=true
// LEVELS-DAG: HeaderSet: built key={{[0-9]+}} header(s), level '+sse4.2', {{.*}} ok=true

// COLD: [stats] incremental: 0 reused, {{[1-9][0-9]*}} compiled
// WARM: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored

eval if defined!(LEVEL_AVX2) || defined!(LEVEL_SSE42) {
    eval MAIN: i32 = 9
} else {
    eval MAIN: i32 = 0
}

// A second argument says the CPU lacks `avx2` (the RUN line checks, as a
// program's own dispatch would before its `unsafe` calls).
fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    // LV: levels 0 1 1 2
    io::println(
        f"levels {MAIN} {sse_line::LEVEL} {sse_more::MORE} {avx_line::LEVEL}",
    )

    if argc > 1 {
        return 0
    }

    // OUT: entry -1
    io::println(f"entry {unsafe avx_line::entry()}")
    return 0
}
