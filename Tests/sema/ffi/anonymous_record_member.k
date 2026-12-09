// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
//
// A C struct's unnamed records: the members of a named field of unnamed
// union type are found through that field (`tok.packet.tx`), and the members
// of an anonymous struct or union are names of the enclosing record
// (`o.a`, `o.x`, and `o.deep` two levels down), as C11 6.7.2.1p13 says.
// anonymous_record_member_errors.k: a name no member has is still R025E.

ffi "c" import "anonymous_record_member.h"

fn main() -> i32 {
    var tok: IoToken
    var l:   i64     = 7
    tok.packet.tx = unsafe &l
    var o: Outer
    o.a    = 3
    o.x    = 4
    o.deep = 5
    o.tag  = 23
    // 3 + 4 + 5 + 23 + 7 = 42
    return o.a + o.x + o.deep + o.tag + (unsafe *tok.packet.tx) as i32
}

// DIAG-NOT: error
