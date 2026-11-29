// `&v[0]` is a std::vector's data pointer and `&v[v.size()]` its end:
// both exist when the vector holds nothing. A Kairo vector's subscript
// traps there, so a class with either stays as it is until a person
// writes data() (`Table::cells`, `Ring::slots`). The address of an
// element at any other index is taken to be in range (`Grid::cells`),
// and an llvm::SmallVector's subscript does not check, so a temp keeps
// the idiom (`scratch`).

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

fn sum_raw(p: unsafe *u32, n: usize) -> u32 {
    var sum: u32 = 0
    for var i: usize = 0; i < n; ++i {
        unsafe {
            sum += *(p + i)
        }
    }

    return sum
}

class Table {
    pub var cells: cxx::std::vector<u32>

    fn Table(self) = default

    pub fn sum(self) -> u32 {
        var unsafe *d = unsafe &self.cells[0]
        return sum_raw(d, self.cells.size())
    }
}

class Ring {
    pub var slots: cxx::std::vector<u32>

    fn Ring(self) = default

    pub fn bytes(self) -> usize {
        var unsafe *first = unsafe &self.slots[1]
        var unsafe *end   = unsafe &self.slots[self.slots.size()]
        return (end as usize) - (first as usize)
    }
}

class Grid {
    pub var cells: [u32]

    fn Grid(self) = default

    pub fn second(self) -> u32 {
        var unsafe *c = unsafe &self.cells[1]
        unsafe {
            return *c
        }
    }
}

pub fn main() -> i32 {
    var t = Table()
    t.cells.push_back(3)
    t.cells.push_back(4)

    var r = Ring()
    r.slots.push_back(1)

    var g = Grid()
    g.cells.push(5)
    g.cells.push(6)

    var scratch = llvm::SmallVector<u32, 2>()
    scratch.push_back(8)
    scratch.push_back(9)
    var unsafe *raw  = unsafe &scratch[0]
    var        whole = sum_raw(raw, scratch.size())

    if t.sum() == 7 && r.slots.size() == 1 && g.second() == 6 && whole == 17 {
        return 0
    }

    return 1
}
