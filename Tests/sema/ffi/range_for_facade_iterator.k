// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
//
// Range-for over an imported range whose iterator gets operator== and != from
// a CRTP base's hidden friends, the shape of clang's ClassTemplateDecl
// specializations() (SpecIterator). The loop must find the comparison and
// visit each element once.

ffi "c++" import "range_for_facade_iterator.h"

fn main() -> i32 {
    var t = Tmpl()
    var *ct = &t
    var n = 0
    for sp in ct->specializations() {
        if !sp->ok() { continue }
        n += sp->v
    }
    return n - 6
}
