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
    pub var items: [u32]
    var     rows:  [[u32]]

    fn Bag(self) = default

    pub fn add(self, x: u32) {
        self.items.push(x)
    }

    pub fn last(self) -> u32 {
        if self.items.is_empty() {
            return 0
        }

        return self.items[self.items.size() - 1]
    }

    pub fn snapshot(self) {
        self.rows.push(self.items.copy())
    }

    pub fn row_count(self) -> usize {
        return self.rows.size()
    }

    pub fn cell(self, r: u32, c: u32) -> u32 {
        return self.rows[r as usize][c as usize]
    }

    pub fn all(self) -> [u32] {
        return self.items.copy()
    }
}

fn widest(const grid: [[u32]]) -> usize {
    var best: usize = 0
    for const *row in grid {
        if row->size() > best {
            best = row->size()
        }
    }

    return best
}

/// The binder of a loop over a const vector points at const rows, and so
/// does the binder of a loop over one of those rows.
fn cells(const grid: [[u32]]) -> u32 {
    var sum: u32 = 0
    for const *row in grid {
        for const *cell in *row {
            sum += *cell
        }
    }

    return sum
}

pub fn main() -> i32 {
    var local: [u32]
    local.reserve(4)
    local.push(7)
    local.push(9)
    local.pop()
    var first = local[0]
    var at0   = local[0]

    var dup = local.copy()
    dup.push(1)
    dup.resize(4, 5)
    var i:   u32 = 3
    var tail     = dup[i as usize]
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

    var grid: [[u32]]
    grid.push(Vector<u32>())
    grid.push(local.copy())
    grid[0].push(4)
    grid[0].push(6)

    var bags: [unsafe *Bag]
    bags.push(unsafe &b)

    var ok = first == 7
        && at0 == 7
        && local.size() == 1
        && tail == 5
        && dup.is_empty()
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
