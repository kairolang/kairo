// A number in braces of a generic body for a field that is of a type it does not
// convert to in the specialization serving the instance is the error it is in
// braces of the concrete type, at the use that makes the instance: it is not cut
// to size. The number as it stands, out of an `if` and out of a block.

fn same_i64(q: i64) -> i64 {
    return q
}

fn same_i32(q: i32) -> i32 {
    return q
}

fn same_u64(q: u64) -> u64 {
    return q
}

fn same_f64(q: f64) -> f64 {
    return q
}

fn same_f32(q: f32) -> f32 {
    return q
}

struct <T> Ri64i32 { var v: T; var k: i64 = 0 }
struct <T> Ri64i32<*T> { var v: *T; var k: i32 = 0 }

fn <T> plain_i64i32(t: T, q: i64) -> Ri64i32<T> {
    return Ri64i32<T> { v: t, k: q }
}

fn <T> picked_i64i32(t: T, q: i64, c: bool) -> Ri64i32<T> {
    return Ri64i32<T> { v: t, k: if (c) => same_i64(q) else => q }
}

fn <T> block_i64i32(t: T, q: i64) -> Ri64i32<T> {
    return Ri64i32<T> { v: t, k: ({ var w = same_i64(q); w }) }
}

struct <T> Ri32i8 { var v: T; var k: i32 = 0 }
struct <T> Ri32i8<*T> { var v: *T; var k: i8 = 0 }

fn <T> plain_i32i8(t: T, q: i32) -> Ri32i8<T> {
    return Ri32i8<T> { v: t, k: q }
}

fn <T> picked_i32i8(t: T, q: i32, c: bool) -> Ri32i8<T> {
    return Ri32i8<T> { v: t, k: if (c) => same_i32(q) else => q }
}

fn <T> block_i32i8(t: T, q: i32) -> Ri32i8<T> {
    return Ri32i8<T> { v: t, k: ({ var w = same_i32(q); w }) }
}

struct <T> Ri32u64 { var v: T; var k: i32 = 0 }
struct <T> Ri32u64<*T> { var v: *T; var k: u64 = 0 }

fn <T> plain_i32u64(t: T, q: i32) -> Ri32u64<T> {
    return Ri32u64<T> { v: t, k: q }
}

fn <T> picked_i32u64(t: T, q: i32, c: bool) -> Ri32u64<T> {
    return Ri32u64<T> { v: t, k: if (c) => same_i32(q) else => q }
}

fn <T> block_i32u64(t: T, q: i32) -> Ri32u64<T> {
    return Ri32u64<T> { v: t, k: ({ var w = same_i32(q); w }) }
}

struct <T> Ru64i64 { var v: T; var k: u64 = 0 }
struct <T> Ru64i64<*T> { var v: *T; var k: i64 = 0 }

fn <T> plain_u64i64(t: T, q: u64) -> Ru64i64<T> {
    return Ru64i64<T> { v: t, k: q }
}

fn <T> picked_u64i64(t: T, q: u64, c: bool) -> Ru64i64<T> {
    return Ru64i64<T> { v: t, k: if (c) => same_u64(q) else => q }
}

fn <T> block_u64i64(t: T, q: u64) -> Ru64i64<T> {
    return Ru64i64<T> { v: t, k: ({ var w = same_u64(q); w }) }
}

struct <T> Ri32bool { var v: T; var k: i32 = 0 }
struct <T> Ri32bool<*T> { var v: *T; var k: bool = false }

fn <T> plain_i32bool(t: T, q: i32) -> Ri32bool<T> {
    return Ri32bool<T> { v: t, k: q }
}

fn <T> picked_i32bool(t: T, q: i32, c: bool) -> Ri32bool<T> {
    return Ri32bool<T> { v: t, k: if (c) => same_i32(q) else => q }
}

fn <T> block_i32bool(t: T, q: i32) -> Ri32bool<T> {
    return Ri32bool<T> { v: t, k: ({ var w = same_i32(q); w }) }
}

struct <T> Rf64f32 { var v: T; var k: f64 = 0.0 }
struct <T> Rf64f32<*T> { var v: *T; var k: f32 = 0.0 }

fn <T> plain_f64f32(t: T, q: f64) -> Rf64f32<T> {
    return Rf64f32<T> { v: t, k: q }
}

fn <T> picked_f64f32(t: T, q: f64, c: bool) -> Rf64f32<T> {
    return Rf64f32<T> { v: t, k: if (c) => same_f64(q) else => q }
}

fn <T> block_f64f32(t: T, q: f64) -> Rf64f32<T> {
    return Rf64f32<T> { v: t, k: ({ var w = same_f64(q); w }) }
}

struct <T> Ri32f32 { var v: T; var k: i32 = 0 }
struct <T> Ri32f32<*T> { var v: *T; var k: f32 = 0.0 }

fn <T> plain_i32f32(t: T, q: i32) -> Ri32f32<T> {
    return Ri32f32<T> { v: t, k: q }
}

fn <T> picked_i32f32(t: T, q: i32, c: bool) -> Ri32f32<T> {
    return Ri32f32<T> { v: t, k: if (c) => same_i32(q) else => q }
}

fn <T> block_i32f32(t: T, q: i32) -> Ri32f32<T> {
    return Ri32f32<T> { v: t, k: ({ var w = same_i32(q); w }) }
}

struct <T> Ri64f64 { var v: T; var k: i64 = 0 }
struct <T> Ri64f64<*T> { var v: *T; var k: f64 = 0.0 }

fn <T> plain_i64f64(t: T, q: i64) -> Ri64f64<T> {
    return Ri64f64<T> { v: t, k: q }
}

fn <T> picked_i64f64(t: T, q: i64, c: bool) -> Ri64f64<T> {
    return Ri64f64<T> { v: t, k: if (c) => same_i64(q) else => q }
}

fn <T> block_i64f64(t: T, q: i64) -> Ri64f64<T> {
    return Ri64f64<T> { v: t, k: ({ var w = same_i64(q); w }) }
}

struct <T> Rf32i32 { var v: T; var k: f32 = 0.0 }
struct <T> Rf32i32<*T> { var v: *T; var k: i32 = 0 }

fn <T> plain_f32i32(t: T, q: f32) -> Rf32i32<T> {
    return Rf32i32<T> { v: t, k: q }
}

fn <T> picked_f32i32(t: T, q: f32, c: bool) -> Rf32i32<T> {
    return Rf32i32<T> { v: t, k: if (c) => same_f32(q) else => q }
}

fn <T> block_f32i32(t: T, q: f32) -> Rf32i32<T> {
    return Rf32i32<T> { v: t, k: ({ var w = same_f32(q); w }) }
}

struct <T> Rf32f16 { var v: T; var k: f32 = 0.0 }
struct <T> Rf32f16<*T> { var v: *T; var k: f16 = 0.0 }

fn <T> plain_f32f16(t: T, q: f32) -> Rf32f16<T> {
    return Rf32f16<T> { v: t, k: q }
}

fn <T> picked_f32f16(t: T, q: f32, c: bool) -> Rf32f16<T> {
    return Rf32f16<T> { v: t, k: if (c) => same_f32(q) else => q }
}

fn <T> block_f32f16(t: T, q: f32) -> Rf32f16<T> {
    return Rf32f16<T> { v: t, k: ({ var w = same_f32(q); w }) }
}

fn main() -> i32 {
    var y: i32 = 3
    plain_i64i32(1, 100)
    plain_i64i32(&y, 100)
    picked_i64i32(&y, 100, true)
    block_i64i32(&y, 100)
    plain_i32i8(1, 100)
    plain_i32i8(&y, 100)
    picked_i32i8(&y, 100, true)
    block_i32i8(&y, 100)
    plain_i32u64(1, 100)
    plain_i32u64(&y, 100)
    picked_i32u64(&y, 100, true)
    block_i32u64(&y, 100)
    plain_u64i64(1, 100)
    plain_u64i64(&y, 100)
    picked_u64i64(&y, 100, true)
    block_u64i64(&y, 100)
    plain_i32bool(1, 100)
    plain_i32bool(&y, 100)
    picked_i32bool(&y, 100, true)
    block_i32bool(&y, 100)
    plain_f64f32(1, 1.5)
    plain_f64f32(&y, 1.5)
    picked_f64f32(&y, 1.5, true)
    block_f64f32(&y, 1.5)
    plain_i32f32(1, 100)
    plain_i32f32(&y, 100)
    picked_i32f32(&y, 100, true)
    block_i32f32(&y, 100)
    plain_i64f64(1, 100)
    plain_i64f64(&y, 100)
    picked_i64f64(&y, 100, true)
    block_i64f64(&y, 100)
    plain_f32i32(1, 1.5)
    plain_f32i32(&y, 1.5)
    picked_f32i32(&y, 1.5, true)
    block_f32i32(&y, 1.5)
    plain_f32f16(1, 1.5)
    plain_f32f16(&y, 1.5)
    picked_f32f16(&y, 1.5, true)
    block_f32f16(&y, 1.5)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } > %t.log
// RUN: %FileCheck %s --input-file=%t.log
// RUN: grep -c "error \[" %t.log | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}30{{$}}
// CHECK-DAG: k:179:5: error [SC028E]: field 'k' of 'Ri64i32<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-DAG: k:180:5: error [SC028E]: field 'k' of 'Ri64i32<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-DAG: k:181:5: error [SC028E]: field 'k' of 'Ri64i32<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-DAG: k:183:5: error [SC028E]: field 'k' of 'Ri32i8<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-DAG: k:184:5: error [SC028E]: field 'k' of 'Ri32i8<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-DAG: k:185:5: error [SC028E]: field 'k' of 'Ri32i8<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-DAG: k:187:5: error [SC028E]: field 'k' of 'Ri32u64<*i32>' is a 'u64', and the braces give it a 'i32'
// CHECK-DAG: k:188:5: error [SC028E]: field 'k' of 'Ri32u64<*i32>' is a 'u64', and the braces give it a 'i32'
// CHECK-DAG: k:189:5: error [SC028E]: field 'k' of 'Ri32u64<*i32>' is a 'u64', and the braces give it a 'i32'
// CHECK-DAG: k:191:5: error [SC028E]: field 'k' of 'Ru64i64<*i32>' is a 'i64', and the braces give it a 'u64'
// CHECK-DAG: k:192:5: error [SC028E]: field 'k' of 'Ru64i64<*i32>' is a 'i64', and the braces give it a 'u64'
// CHECK-DAG: k:193:5: error [SC028E]: field 'k' of 'Ru64i64<*i32>' is a 'i64', and the braces give it a 'u64'
// CHECK-DAG: k:195:5: error [SC028E]: field 'k' of 'Ri32bool<*i32>' is a 'bool', and the braces give it a 'i32'
// CHECK-DAG: k:196:5: error [SC028E]: field 'k' of 'Ri32bool<*i32>' is a 'bool', and the braces give it a 'i32'
// CHECK-DAG: k:197:5: error [SC028E]: field 'k' of 'Ri32bool<*i32>' is a 'bool', and the braces give it a 'i32'
// CHECK-DAG: k:199:5: error [SC028E]: field 'k' of 'Rf64f32<*i32>' is a 'f32', and the braces give it a 'f64'
// CHECK-DAG: k:200:5: error [SC028E]: field 'k' of 'Rf64f32<*i32>' is a 'f32', and the braces give it a 'f64'
// CHECK-DAG: k:201:5: error [SC028E]: field 'k' of 'Rf64f32<*i32>' is a 'f32', and the braces give it a 'f64'
// CHECK-DAG: k:203:5: error [SC028E]: field 'k' of 'Ri32f32<*i32>' is a 'f32', and the braces give it a 'i32'
// CHECK-DAG: k:204:5: error [SC028E]: field 'k' of 'Ri32f32<*i32>' is a 'f32', and the braces give it a 'i32'
// CHECK-DAG: k:205:5: error [SC028E]: field 'k' of 'Ri32f32<*i32>' is a 'f32', and the braces give it a 'i32'
// CHECK-DAG: k:207:5: error [SC028E]: field 'k' of 'Ri64f64<*i32>' is a 'f64', and the braces give it a 'i64'
// CHECK-DAG: k:208:5: error [SC028E]: field 'k' of 'Ri64f64<*i32>' is a 'f64', and the braces give it a 'i64'
// CHECK-DAG: k:209:5: error [SC028E]: field 'k' of 'Ri64f64<*i32>' is a 'f64', and the braces give it a 'i64'
// CHECK-DAG: k:211:5: error [SC028E]: field 'k' of 'Rf32i32<*i32>' is a 'i32', and the braces give it a 'f32'
// CHECK-DAG: k:212:5: error [SC028E]: field 'k' of 'Rf32i32<*i32>' is a 'i32', and the braces give it a 'f32'
// CHECK-DAG: k:213:5: error [SC028E]: field 'k' of 'Rf32i32<*i32>' is a 'i32', and the braces give it a 'f32'
// CHECK-DAG: k:215:5: error [SC028E]: field 'k' of 'Rf32f16<*i32>' is a 'f16', and the braces give it a 'f32'
// CHECK-DAG: k:216:5: error [SC028E]: field 'k' of 'Rf32f16<*i32>' is a 'f16', and the braces give it a 'f32'
// CHECK-DAG: k:217:5: error [SC028E]: field 'k' of 'Rf32f16<*i32>' is a 'f16', and the braces give it a 'f32'
