// A local, a field with the methods that use it, a parameter and return
// chain through Chain.k, nested vectors, a vector of pointers, and the
// reads that copy. Every vector here stays inside Kairo code, so every
// class converts. The program exits 0 before and after the conversion.

ffi "c++" import "vector"

import Chain::{
    append,
    double_first,
    evens,
    total,
}

class Bag {
    pub var items: cxx::std::vector<u32>
    var     rows:  cxx::std::vector<cxx::std::vector<u32>>

    fn Bag(self) = default

    pub fn add(self, x: u32) {
        self.items.push_back(x)
    }

    pub fn last(self) -> u32 {
        if self.items.empty() {
            return 0
        }

        return self.items.back()
    }

    pub fn snapshot(self) {
        self.rows.push_back(self.items)
    }

    pub fn row_count(self) -> usize {
        return self.rows.size()
    }

    pub fn cell(self, r: u32, c: u32) -> u32 {
        return self.rows[r][c]
    }

    pub fn all(self) -> cxx::std::vector<u32> {
        return self.items
    }
}

fn widest(const grid: cxx::std::vector<cxx::std::vector<u32>>) -> usize {
    var best: usize = 0
    for *row in grid {
        if row->size() > best {
            best = row->size()
        }
    }

    return best
}

/// The binder of a loop over a const vector points at const rows, and so
/// does the binder of a loop over one of those rows.
fn cells(const grid: cxx::std::vector<cxx::std::vector<u32>>) -> u32 {
    var sum: u32 = 0
    for *row in grid {
        for *cell in *row {
            sum += *cell
        }
    }

    return sum
}

pub fn main() -> i32 {
    var local = cxx::std::vector<u32>()
    local.reserve(4)
    local.push_back(7)
    local.push_back(9)
    local.pop_back()
    var first = local.front()
    var at0   = local.at(0)

    var dup = local
    dup.push_back(1)
    dup.resize(4, 5)
    var i:   u32 = 3
    var tail     = dup[i]
    dup.clear()

    var ids = evens(10)
    append(&ids, 100)
    double_first(unsafe &ids)
    var sum = total(ids)

    var b = Bag()
    b.add(1)
    b.add(2)
    b.snapshot()
    b.add(3)
    b.snapshot()
    var seen = b.all()

    var grid = cxx::std::vector<cxx::std::vector<u32>>()
    grid.push_back(cxx::std::vector<u32>())
    grid.push_back(local)
    grid[0].push_back(4)
    grid[0].push_back(6)

    var bags = cxx::std::vector<unsafe *Bag>()
    bags.push_back(unsafe &b)

    var ok = first == 7
        && at0 == 7
        && local.size() == 1
        && tail == 5
        && dup.empty()
        && sum == 120
        && b.last() == 3
        && b.row_count() == 2
        && b.cell(1, 2) == 3
        && seen.size() == 3
        && widest(grid) == 2
        && cells(grid) == 17
        && bags[0]->last() == 3
    if ok {
        return 0
    }

    return 1
}
