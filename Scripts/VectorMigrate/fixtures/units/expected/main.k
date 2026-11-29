// What can be written apart: a unit is the classes that only build
// together, and a unit whose every edit is in one directory can be
// written, and built, before the rest.
//
// `Store::ids` (a/) and `Marks::seen` (b/) are each used in their own
// directory alone: two confined units. `Shared::all` is declared in a/
// and grown in b/, so its one class spans both. `total` (a/) reads a
// vector through a slice parameter, and `sum_twice` (b/) hands it a local
// of its own: two classes, each in one directory, which only build
// together (a std::vector is no slice), so they are one unit that spans.
//
// With --confined the first two are written and the program is built
// (expected.confined/); then everything is.

import a::Store::*
import b::Tally::*

pub fn main() -> i32 {
    var s = Store()
    s.add(1)
    s.add(2)

    var m = Marks()
    m.mark(5)

    var sh = Shared()
    fill(&sh)

    if s.count() == 2 && m.count() == 1 && sh.all.size() == 1 && sum_twice(4) == 8 {
        return 0
    }

    return 1
}
