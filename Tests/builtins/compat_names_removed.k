// The old library's member names are gone from the builtin root: a call of
// one is an unknown member, and the name's replacement is the way to spell it.

fn main() -> i32 {
    var s = "hello world"
    var v: [i32]
    var m: {u64: u64}
    var h: {u64}

    var a = s.length()
    var b = s.as_ptr()
    var c = s.empty()
    var d = s.subslice(6, 5)

    v.push_back(1)
    v.pop_back()
    var e = v.empty()
    var f = v.front()
    var g = v.back()

    m.emplace(1, 10)
    m.erase(1)
    m.erase_ordered(1)
    var i = m.empty()

    h.erase(1)
    h.erase_ordered(1)
    var j = h.empty()

    // the replacements
    var k = s.size() + s.data()[0] as usize
    var l = s[6..11].copy()
    v.push(1)
    var n? = v.pop()
    var o = v.is_empty()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: :10:{{[0-9]+}}: error [R025E]: no member named 'length' in 'string'
// CHECK-DAG: :11:{{[0-9]+}}: error [R025E]: no member named 'as_ptr' in 'string'
// CHECK-DAG: :12:{{[0-9]+}}: error [R025E]: no member named 'empty' in 'string'
// CHECK-DAG: :13:{{[0-9]+}}: error [R025E]: no member named 'subslice' in 'string'
// CHECK-DAG: :15:{{[0-9]+}}: error [R025E]: no member named 'push_back' in 'Vector'
// CHECK-DAG: :16:{{[0-9]+}}: error [R025E]: no member named 'pop_back' in 'Vector'
// CHECK-DAG: :17:{{[0-9]+}}: error [R025E]: no member named 'empty' in 'Vector'
// CHECK-DAG: :18:{{[0-9]+}}: error [R025E]: no member named 'front' in 'Vector'
// CHECK-DAG: :19:{{[0-9]+}}: error [R025E]: no member named 'back' in 'Vector'
// CHECK-DAG: :21:{{[0-9]+}}: error [R025E]: no member named 'emplace' in 'HashMap'
// CHECK-DAG: :22:{{[0-9]+}}: error [R025E]: no member named 'erase' in 'HashMap'
// CHECK-DAG: :23:{{[0-9]+}}: error [R025E]: no member named 'erase_ordered' in 'HashMap'
// CHECK-DAG: :24:{{[0-9]+}}: error [R025E]: no member named 'empty' in 'HashMap'
// CHECK-DAG: :26:{{[0-9]+}}: error [R025E]: no member named 'erase' in 'HashSet'
// CHECK-DAG: :27:{{[0-9]+}}: error [R025E]: no member named 'erase_ordered' in 'HashSet'
// CHECK-DAG: :28:{{[0-9]+}}: error [R025E]: no member named 'empty' in 'HashSet'
