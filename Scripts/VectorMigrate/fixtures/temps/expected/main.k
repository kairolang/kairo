// Temps: locals whose vector is built and dropped inside one function.
//
// A temp becomes an llvm::SmallVector<T, N>, which keeps its first N
// elements in the frame and spills to the heap past them, and whose
// members are a std::vector's. `two` is pushed to twice; `cells` in two
// loops with constant counts (3 * 2, so N is 8). `both` is handed to a
// const parameter, which becomes a slice: the argument is written as a
// slice of the buffer's storage. `names` holds strings and grows past N,
// `three` is looped over, `again` is assigned a fresh vector, `ranks` is
// sorted through its iterators and read with `at`, `sevens` is
// constructed with a count.
//
// N is a bound the facts prove (`two`, `cells`, `three`, `ranks`), else
// what the size profile measured at the site (`many`: 16), else the
// constant of a reserve (`few`), else 8. `lots` stays a vector: the
// profile shows it holds hundreds of elements. So does `rows`: the
// profile says 32 of them, and 32 records would take more than 512 bytes
// of the frame. `out` is no temp: it leaves its function.

ffi "c++" import "vector"
ffi "c++" import "algorithm"
ffi "c++" import "llvm/ADT/SmallVector.h"

fn total(xs: [const u32;]) -> u32 {
    var sum: u32 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        sum += xs[i]
    }

    return sum
}

fn pair(a: u32, b: u32) -> u32 {
    var two = llvm::SmallVector<u32, 2>()
    two.push_back(a)
    two.push_back(b)
    if two.empty() {
        return 0
    }

    return two[0] + two[1]
}

fn grid() -> u32 {
    var cells: llvm::SmallVector<u32, 8>
    for var r: u32 = 0; r < 3; ++r {
        for var c: u32 = 0; c < 2; ++c {
            cells.push_back(r * c)
        }
    }

    var sum: u32 = 0
    for var i: usize = 0; i < cells.size(); ++i {
        sum += cells[i]
    }

    var last: u32 = 5
    return sum + cells[last] + cells[cells.size() - 1]
}

fn hinted(n: u32) -> usize {
    var few = llvm::SmallVector<u32, 4>()
    few.reserve(4)
    for var i: u32 = 0; i < n; ++i {
        few.push_back(i)
    }

    return few.size()
}

fn named(n: u32) -> usize {
    var names = llvm::SmallVector<string, 8>()
    for var i: u32 = 0; i < n; ++i {
        var s: string = "name-"
        for var j: u32 = 0; j < i; ++j {
            s.push('x' as u8)
        }

        names.push_back(s)
    }

    var sum: usize = 0
    for *s in names {
        sum += s->size()
    }

    return sum
}

fn shared() -> u32 {
    var both = llvm::SmallVector<u32, 2>()
    both.push_back(4)
    both.push_back(5)
    return total(Slice<const u32>(both.data(), both.size()))
}

fn walked() -> u32 {
    var three = llvm::SmallVector<u32, 4>()
    three.push_back(1)
    three.push_back(2)
    three.push_back(3)
    var sum: u32 = 0
    for x in three {
        sum += x
    }

    return sum + total(Slice<const u32>(three.data(), three.size()))
}

fn reset() -> usize {
    var again = llvm::SmallVector<u32, 8>()
    again.push_back(1)
    again = llvm::SmallVector<u32, 8>()
    again.push_back(2)
    return again.size()
}

fn ranked() -> u32 {
    var ranks = llvm::SmallVector<u32, 4>()
    ranks.push_back(9)
    ranks.push_back(4)
    ranks.push_back(6)
    cxx::std::sort(ranks.begin(), ranks.end())
    return ranks[0] * 100 + ranks[1] * 10 + ranks.back()
}

fn filled() -> u32 {
    var sevens = llvm::SmallVector<u32, 8>(3, 7)
    sevens.push_back(1)
    return sevens[0] + sevens[3]
}

fn open_ended(n: u32) -> usize {
    var many = llvm::SmallVector<u32, 16>()
    for var i: u32 = 0; i < n; ++i {
        many.push_back(i)
    }

    return many.size()
}

fn large(n: u32) -> usize {
    var lots: [u32]
    for var i: u32 = 0; i < n; ++i {
        lots.push(i)
    }

    return lots.size()
}

struct Row {
    pub var a: u64 = 0
    pub var b: u64 = 0
}

fn wide(n: u32) -> usize {
    var rows: [Row]
    for var i: u32 = 0; i < n; ++i {
        var r: Row
        r.a = (i as u64)
        rows.push(r)
    }

    return rows.size()
}

fn handed() -> [u32] {
    var out: [u32]
    out.push(1)
    return out
}

pub fn main() -> i32 {
    var got = handed()
    var ok = pair(2, 3) == 5
        && grid() == 7
        && hinted(3) == 3
        && named(40) == 980
        && shared() == 9
        && walked() == 12
        && reset() == 1
        && ranked() == 469
        && filled() == 8
        && open_ended(40) == 40
        && large(500) == 500
        && wide(30) == 30
        && got.size() == 1
    if ok {
        return 0
    }

    return 1
}
