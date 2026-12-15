// RUN: rm -f %t.exe
// RUN: cd %S && %kairo main.k -o %t.exe --interface-pch=off
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo main.k -o %t.exe --interface-pch=on
// RUN: %t.exe
//
// A record whose body builds or destroys a C++ container instantiates the
// container's members right there (they are constexpr), so the element type has
// to be defined first, although the container's layout does not need it:
// otherwise "arithmetic on a pointer to an incomplete type". Each shape writes
// such a body: a default argument's temporary, an ADT's payload, a memberwise
// constructor, a witness's forwarder. A container that stores its element inline
// (std::optional) needs it for its own layout.

import shapes::{
    DefaultArg,
    Inline,
    Path,
    again,
    box_payload,
    link,
    memberwise,
    payload,
}

fn main() -> i32 {
    var d = DefaultArg()
    if d.count() != 4 {
        return 1
    }

    var p = payload()
    var b = box_payload()
    var m = memberwise()
    if !m.flag || m.p.segs.size() != 0 {
        return 2
    }

    var l = link()
    if l.ring.links.size() != 0 {
        return 3
    }

    var i = Inline()
    if i.held.has_value() {
        return 4
    }

    return again(Path()) - 1
}
