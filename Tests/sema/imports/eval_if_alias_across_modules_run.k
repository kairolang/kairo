// A type alias declared in a module-level `eval if` of another file, named
// there as a return type of a method and of a free function and as a field
// type, through a glob import and qualified: it resolves to the branch the
// condition takes, in both branches.

import self::inputs::eval_if_alias::wide
import self::inputs::eval_if_alias::wide::*
import std::io

class Holder {
    var v: wide::Wide

    fn Holder(self, v: Wide) {
        self.v = v
    }

    fn get(const self) -> Wide {
        return self.v
    }

    fn get_q(const self) -> wide::Wide {
        return self.v
    }
}

fn twice(x: Wide) -> wide::Wide {
    return x * (2 as Wide)
}

fn main() -> i32 {
    var h = Holder(half(10 as Wide))
    io::println(f"{(twice(h.get()) + h.get_q()) as i64} {sizeof Wide}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.wide.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=NARROW
// NARROW: 15 8
// RUN: %kairo %s -DWIDE -o %t.wide.exe --cache-dir %t.d
// RUN: %t.wide.exe | %FileCheck %s --check-prefix=WIDE
// WIDE: 15 16
