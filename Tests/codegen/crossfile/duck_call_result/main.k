// RUN: rm -f %t.exe
// RUN: cd %S && %kairo -fduck-generics main.k -o %t.exe --interface-pch=off
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo -fduck-generics main.k -o %t.exe --interface-pch=on
// RUN: %t.exe
//
// A `<T: type>` body calls functions over T's values: the call has no type
// until an instance is made, but this file, which makes one, needs the class
// the function returns by value, or points to, complete. Nothing here names it.

import duck::Duck
import facts::Ctx

pub class Typer {
    pub var sc: *Ctx

    pub fn Typer(self, c: *Ctx) {
        self.sc = c
    }
}

fn main() -> i32 {
    var c = Ctx()
    var t = Typer(&c)
    var d = Duck<Typer>()
    d.d = unsafe (&t)
    return d.through_pointer() + d.by_value() - 5
}
