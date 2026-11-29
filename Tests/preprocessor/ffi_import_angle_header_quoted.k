// The quoted spelling of the headers ffi_import_angle_header.k writes in
// angle brackets: it imports them with no diagnostic, and the same uses
// resolve.

ffi "c++" import "sys/time.h"
ffi "c" import "time.h"

fn main() -> i32 {
    var tv: timeval
    var r = gettimeofday(unsafe &tv, &null)
    var d = daylight
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// CHECK-NOT: error
