// Only inner/ is in the roots (see args); this file is walked and never
// edited. `ids` is read here by a subscript, which reads the same on a
// Kairo vector: it converts. `names` is read here through empty(), which
// a Kairo vector spells is_empty(): the edit would fall outside the
// roots, so its class is kept. `local` is declared outside the roots and
// is not reported.

ffi "c++" import "vector"

import inner::Store::Store

pub fn main() -> i32 {
    var s = Store()
    s.add(4)
    var first = s.ids[0]
    var none  = s.names.empty()

    var local = cxx::std::vector<u32>()
    local.push_back(first)

    if first == 4 && !none && local.size() == 1 {
        return 0
    }

    return 1
}
