// A field of a C++ record declared in one header and defined in another is
// named from the defining header's table, as a member function is
// (member_name_defining_header.k). Read through the forward declaration's
// table, the last field's name index lies past that table's end and the
// compiler aborted ("ArenaList::get: index out of bounds").
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe

ffi "c++" import "inputs/o41/top.h"

fn main() -> i32 {
    var r = q::R()
    var p = q::Plain()
    r.f_last += p.p_last
    return r.f_last - 42
}
