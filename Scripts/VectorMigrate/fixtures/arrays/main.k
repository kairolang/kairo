// Vectors with a constant size.
//
// A vector built with a constant count (`table`, `zeros`, `typed`), or
// sized once by a `resize` with one in its record's constructor (`cells`,
// `marks`), that is never resized, assigned or handed over whole becomes
// a fixed array. A fill value becomes a `fill`. A `const` parameter that
// reads one is a slice, which an array gives as a vector does (`sum`).
//
// One that grows later (`grown`), or whose count is not a constant
// (`sized`), stays as the walk left it: a construction with arguments
// has no spelling as a Kairo vector the tool is certain of.

ffi "c++" import "vector"

class Board {
    pub var cells: cxx::std::vector<u32>
    pub var marks: cxx::std::vector<u8>

    fn Board(self) {
        self.cells.resize(9)
        self.marks.resize(4, 7)
    }

    pub fn set(self, at: usize, v: u32) {
        self.cells[at] = v
    }
}

fn sum(const xs: cxx::std::vector<u32>) -> u32 {
    var out: u32 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        out += xs[i]
    }

    return out
}

pub fn main() -> i32 {
    var table = cxx::std::vector<u32>(8, 3)
    table[2] = 5

    var zeros = cxx::std::vector<u32>(4)

    var typed: cxx::std::vector<u32> = cxx::std::vector<u32>(2, 1)

    var grown = cxx::std::vector<u32>(2, 1)
    grown.push_back(4)

    var n:    usize = 3
    var sized       = cxx::std::vector<u32>(n, 0)

    var b = Board()
    b.set(1, 6)

    var ok = sum(table) == 26
        && sum(zeros) == 0
        && sum(typed) == 2
        && grown.size() == 3
        && sized.size() == 3
        && b.cells.size() == 9
        && b.cells[1] == 6
        && b.marks[3] == 7
    if ok {
        return 0
    }

    return 1
}
