// A C++ header is imported as a string: `ffi "c++" import "sys/time.h"`.
// The include spelling `<sys/time.h>` is S064E with a fix-it that quotes
// it; the header is still imported as the quoted form. A `<` with no `>`
// on its line is S064E and imports nothing.

ffi "c++" import <sys/time.h>
ffi "c" import <time.h>
ffi "c++" import <stdio.h

fn main() -> i32 {
    var tv: timeval
    var r = gettimeofday(unsafe &tv, &null)
    var d = daylight
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:"
// CHECK: ffi_import_angle_header.k:6:18: error [S064E]: an ffi import names its header as a string; write '"sys/time.h"'
// CHECK-NEXT: fix-it:"{{.*}}ffi_import_angle_header.k":{6:18-6:30}:"\"sys/time.h\""
// CHECK: ffi_import_angle_header.k:7:16: error [S064E]: an ffi import names its header as a string; write '"time.h"'
// CHECK-NEXT: fix-it:"{{.*}}ffi_import_angle_header.k":{7:16-7:24}:"\"time.h\""
// CHECK: ffi_import_angle_header.k:8:18: error [S064E]: expected '>' to close the header name; an ffi import names its header as a string
