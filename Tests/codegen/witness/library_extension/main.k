// A library's `extend u8 impl Show` is part of the library's instances: an
// importer that never imports the extension still gets the library generic
// instantiated with u8, and a bound met by the importer's own extension of its
// own type works beside it. Each call is written and inferred.

ffi "c++" import "wrap.h"

import self::gen::*
import self::show::*

struct Tag {
    var n: i32
}

extend Tag impl Show {
    fn show(const self) -> i32 {
        return self.n
    }
}

fn main() -> i32 {
    var b: u8 = 5
    var t = Tag { n: 7 }

    // the library's own u8, whatever the caller's T is
    if own_u8(t) != 101 || own_u8<i32>(1) != 101 {
        return 1
    }

    if mixed(t) != 109 || mixed<Tag>(t) != 109 {
        return 2
    }

    var h = Holder<Tag>(Tag { n: 1 })
    if h.get() != 104 || h.twice() != 208 || Holder(Tag { n: 2 }).get() != 105 {
        return 3
    }

    // the importer's own bound, met by the importer's own type
    var ot: Tag? = Tag { n: 7 }
    if sum([Tag { n: 1 }, Tag { n: 2 }]) != 3 || orelse(ot) != 7 || orelse<Tag>(null) != 0 {
        return 4
    }

    var w = Wrap<Tag>(Tag { n: 9 })
    if read(w) != 9 || read<Tag>(w) != 9 || read_typed(w) != 9 {
        return 5
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
