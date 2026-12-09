// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
//
// The header of anonymous_record_member.k imported as C++: an anonymous
// union's members are names of the enclosing class there too.

ffi "c++" import "anonymous_record_member.h"

fn main() -> i32 {
    var tok: IoToken
    var l:   i64     = 7
    tok.packet.tx = unsafe &l
    var o: Outer
    o.a    = 3
    o.x    = 4
    o.deep = 5
    o.tag  = 23
    return o.a + o.x + o.deep + o.tag + (unsafe *tok.packet.tx) as i32
}

// DIAG-NOT: error
