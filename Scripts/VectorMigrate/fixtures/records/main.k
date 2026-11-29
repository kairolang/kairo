// Records and containers that hold a vector.
//
// `Row` is copied: with a [T] field it could no longer be, so its field
// keeps its type, and so does the field of `Tagged`, which a copied
// class derives. `Sheet` is never copied: its field converts. A vector
// that is an argument of another type (`by_id`), and a vector held in a
// Kairo container (`lists`), are not followed (MANUAL).

ffi "c++" import "vector"
ffi "c++" import "map"

class Row {
    pub var cells: cxx::std::vector<u32>

    fn Row(self) = default
}

class Sheet {
    pub var widths: cxx::std::vector<u32>

    fn Sheet(self) = default
}

class Tagged {
    pub var tags: cxx::std::vector<u32>

    fn Tagged(self) = default
}

class Named derives Tagged {
    pub var id: u32 = 0

    fn Named(self) = default
}

pub fn main() -> i32 {
    var a = Row()
    a.cells.push_back(1)
    var b = a
    b.cells.push_back(2)

    var s = Sheet()
    s.widths.push_back(3)

    var n = Named()
    n.tags.push_back(6)
    var m = n

    var by_id: cxx::std::map<u32, cxx::std::vector<u32>>
    by_id[1].push_back(4)

    var lists: [cxx::std::vector<u32>]
    var one                            = cxx::std::vector<u32>()
    one.push_back(5)
    lists.push(one)

    var ok = a.cells.size() == 1
        && b.cells.size() == 2
        && s.widths.size() == 1
        && m.tags.size() == 1
        && n.tags.size() == 1
        && by_id[1].size() == 1
        && lists[0].size() == 1
    if ok {
        return 0
    }

    return 1
}
