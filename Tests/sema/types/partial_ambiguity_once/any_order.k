// The file that reports is the first in import order, whatever order the files
// are checked in
import self::user0::*
import self::user1::*
import self::user2::*
import self::user3::*
import self::user4::*
import self::user5::*
import self::user6::*
import self::user7::*

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: for s in 0 1 2 3 4 5 6 7 8; do for t in 1 4; do { %kairo %s --type-check-only --threads=$t --sema-order-seed=$s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error || exit 1; done; done
// CHECK: user0.k:5:12: error [SC157E]: ambiguous partial specializations of 'Pair' for these arguments
