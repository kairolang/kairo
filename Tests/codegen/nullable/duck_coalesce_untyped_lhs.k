// `x ?? y` whose `x` is a duck call's result (a local, or the call itself)
// has no Kairo type in a `: type` body: it lowers the same as for a typed
// nullable, the instance reads the payload.

import std::io::println

class Table {
    pub fn find(self, k: i32) -> i32? {
        if k > 0 {
            return k
        }

        return null
    }
}

fn <D: type> pick(d: *D, k: i32) -> i32 {
    var x = d->find(k)
    return x ?? 7
}

fn <D: type> direct(d: *D, k: i32) -> i32 {
    return d->find(k) ?? 9
}

fn main() {
    var t = Table()
    println(f"{pick(&t, 3)} {pick(&t, 0)} {direct(&t, 4)} {direct(&t, 0)}")
}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3 7 4 9
