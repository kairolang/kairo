// REQUIRES: run-x86_64-linux-musl
// RUN: rm -f %t.exe
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %kairo %s --target x86_64-linux-musl -o %t.exe --cache-dir %t.d
// RUN: %t.exe
//
// musl's <bits/alltypes.h> has no include guard: each includer gets the
// types it asks for. The shared header set enters it without timespec,
// clock.k's guarded set with it. Importing reader.k first
// indexes the guarded set first.
// The record must have its members whichever set is indexed first.
// CHECK-NOT: error

import reader
import tail

fn main() -> i32 {
    return if (reader::total() == 16 && tail::one() == 1) => (0) else => (1)
}
