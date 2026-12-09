// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// Only the members of an unnamed record are found through it: a name no
// member has stays R025E, through the field and on the enclosing record.
// anonymous_record_member.k: the members that exist.

ffi "c" import "anonymous_record_member.h"

fn main() -> i32 {
    var tok: IoToken
    var o:   Outer
    // CHECK: anonymous_record_member_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [R025E]: no member named 'nope'
    tok.packet.nope = 1
    // CHECK: anonymous_record_member_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [R025E]: no member named 'packet'
    o.packet = 2
    return 0
}
