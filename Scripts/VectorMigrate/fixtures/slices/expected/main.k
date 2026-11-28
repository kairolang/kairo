// Parameters that only read a vector.
//
// A `const` parameter that reads its vector and keeps nothing of it
// becomes a slice when every argument of it is a local or a temporary of
// its caller (`total`, `last_or`, `widest`, and `twice`, which hands its
// vector on to `total`). An argument no longer ties its declaration to
// such a parameter: `ids` and the value of `make` are classes of their
// own.
//
// It stays a const reference, which follows a vector that grows, when an
// argument is a field (`weigh`), or when a vector of its class grows
// inside the function (`absorb`, called with the very field it grows). A
// parameter that copies its vector wants one of its own (`keep`). One
// that reads through a pointer is a view by its shape, which the tool
// leaves to a person (`count`).

ffi "c++" import "vector"

class Bag {
    pub var items: [u32]

    fn Bag(self) = default

    pub fn absorb(self, const seen: [u32]) {
        var n = seen.size()
        for var i: usize = 0; i < n; ++i {
            self.items.push(seen[i])
        }
    }
}

fn total(xs: [const u32;]) -> u32 {
    var sum: u32 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        sum += xs[i]
    }

    return sum
}

fn last_or(xs: [const u32;], other: u32) -> u32 {
    if xs.is_empty() {
        return other
    }

    return xs[xs.size() - 1]
}

fn twice(xs: [const u32;]) -> u32 {
    return total(xs) + total(xs)
}

fn widest(grid: [const [u32];]) -> usize {
    var best: usize = 0
    for const *row in grid {
        if row->size() > best {
            best = row->size()
        }
    }

    return best
}

fn weigh(const xs: [u32]) -> usize {
    return xs.size()
}

fn keep(const xs: [u32]) -> [u32] {
    var mine = xs.copy()
    mine.push(0)
    return mine
}

fn count(xs: *[u32]) -> usize {
    return xs->size()
}

fn make(n: u32) -> [u32] {
    var out: [u32]
    for var i: u32 = 0; i < n; ++i {
        out.push(i)
    }

    return out
}

pub fn main() -> i32 {
    var ids: [u32]
    ids.push(1)
    ids.push(2)
    var sums = total(ids) + total(make(4)) + twice(ids) + last_or(ids, 9)

    var grid: [[u32]]
    grid.push(ids.copy())
    grid.push(make(5))

    var b = Bag()
    b.items.push(5)
    b.absorb(b.items)
    var held = weigh(b.items)

    var kept = keep(ids)
    var n    = count(&kept)

    var ok = sums == 17 && widest(grid) == 5 && held == 2 && n == 3
    if ok {
        return 0
    }

    return 1
}
