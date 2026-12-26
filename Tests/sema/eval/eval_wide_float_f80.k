// f256 and f512 run in an eval context, but a conversion between either and
// f80 has no compile-time form (it reads and writes the x87 bytes), nor
// does f8, nor parsing text into an f256: each stays SC116E or SC189E at
// the Kairo source.

eval X80: f80 = 1.5
eval A: f80 = 1.5f256 as f80
eval B: f256 = X80 as f256
eval C: f512 = X80 as f512
eval D: f80 = 2.0f512 as f80
eval Q: f8e4m3 = 1.0
eval P: bool = F256::from_string("1.5") == null
eval OK: f64 = (1.5f256 * 2.0) as f64

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-x86_64
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: eval_wide_float_f80.k:6:
// CHECK: eval_wide_float_f80.k:7:15: error [SC116E]: a conversion from 'f256' to 'f80' in an eval context is not yet supported
// CHECK: eval_wide_float_f80.k:8:16: error [SC116E]: a conversion from 'f80' to 'f256' in an eval context is not yet supported
// CHECK: eval_wide_float_f80.k:9:16: error [SC116E]: a conversion from 'f80' to 'f512' in an eval context is not yet supported
// CHECK: eval_wide_float_f80.k:10:15: error [SC116E]: a conversion from 'f512' to 'f80' in an eval context is not yet supported
// CHECK: eval_wide_float_f80.k:11:18: error [SC116E]: an 'f8e4m3' value in an eval context is not yet supported
// CHECK: eval_wide_float_f80.k:12:16: error [SC189E]: an eval context can call only 'eval' functions; 'from_string'
// CHECK-NOT: eval_wide_float_f80.k:13:
