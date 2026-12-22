// RUN: { env KAIRO_DEBUG_FORCE_WAVE_ICE=1 %kairo %s --type-check-only --threads=8 2>&1 || true; } | %FileCheck %s
//
// An internal compiler error aborts while the preprocessor's walks still hold
// what they reported, each file in a sink of its own. The abort prints the
// sinks of every finished walk, not only the failing one's, in the wave's
// dispatch order. KAIRO_DEBUG_FORCE_WAVE_ICE forces an ICE once a wave that
// reported errors has run all its walks and before any of them is drained.

import self::inputs::ice_flushes_other_tasks::part0::*
import self::inputs::ice_flushes_other_tasks::part1::*
import self::inputs::ice_flushes_other_tasks::part2::*

fn main() -> i32 { return 0 }

// CHECK: part0.k:4:1: error [R010E]: "part0 stops here"
// CHECK: part1.k:4:1: error [R010E]: "part1 stops here"
// CHECK: part2.k:4:1: error [R010E]: "part2 stops here"
// CHECK: Kairo Internal Compiler Error: forced by KAIRO_DEBUG_FORCE_WAVE_ICE
