// A record with a vector field cannot be copied once the field is a
// Kairo vector, so a record that is copied keeps its C++ field.
//
// A by-value read that is the last read of a plain local is no copy: the
// record is moved there, which is all the C++ copy was used for. `Entry`
// is built in a local and handed to a list at its last read, so `ids`
// converts. `Pair` is read by value and used again: that copy is real,
// and `xs` stays as it is.

ffi "c++" import "vector"

class Entry {
    pub var ids: cxx::std::vector<u32>
    pub var tag: u32                   = 0

    fn Entry(self) = default
}

class Book {
    pub var entries: [Entry]

    fn Book(self) = default

    pub fn add(self, tag: u32) {
        var e = Entry()
        e.tag = tag
        e.ids.push_back(tag)
        self.entries.push(e)
    }
}

class Pair {
    pub var xs: cxx::std::vector<u32>

    fn Pair(self) = default
}

pub fn main() -> i32 {
    var b = Book()
    b.add(3)
    b.add(4)

    var p = Pair()
    p.xs.push_back(1)
    var q = p
    q.xs.push_back(2)

    if b.entries.size() == 2
        && b.entries[1].ids.size() == 1
        && p.xs.size() == 1
        && q.xs.size() == 2 {
        return 0
    }

    return 1
}
