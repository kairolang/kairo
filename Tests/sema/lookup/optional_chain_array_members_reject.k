// Through `?.` and `?->` a fixed array's members are its slice view's, as
// through `.` and `->`: a const array is viewed as `[const T;]`, so a
// member that mutates is R025E, and a name no view declares is the plain
// miss. A record that converts to a slice keeps the miss through `?->`:
// the note names the conversion, which only `.` and `->` apply.

class Buf {
    pub var data: [i32; 3] = [1, 2, 3]

    pub fn Buf(self) { }

    @implicit fn op as (const self) -> [const i32;] {
        return self.data[0..]
    }
}

fn reads(q: *[i32; 3]?) -> usize {
    return q?->size() ?? 0
}

fn mutates(q: *const [i32; 3]?) {
    q?->reverse()
}

fn unknown(q: *[i32; 3]?) {
    q?->frobnicate()
}

fn converts(b: *Buf?) -> usize {
    return b?->size() ?? 0
}

fn converts_plain(b: *Buf) -> usize {
    return b->size()
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: optional_chain_array_members_reject.k:22:9: error [R025E]: no member named 'reverse' in a const '[i32; 3]': it is viewed as '[const i32;]', which has none
// CHECK: optional_chain_array_members_reject.k:26:9: error [R025E]: no member named 'frobnicate' in '[i32; 3]'
// CHECK: optional_chain_array_members_reject.k:30:16: error [R025E]: no member named 'size' in 'Buf'
// CHECK-NEXT: optional_chain_array_members_reject.k:12:{{[0-9]+}}: note [I900N]: '[const i32;]' has 'size', and 'Buf' converts to it here, but '?->' applies no conversion; test for null first and use '->'
