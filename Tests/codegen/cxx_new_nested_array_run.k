// `@cxx::new [T; n]` with T itself a fixed array allocates n of them, an
// `unsafe *T`, and `@cxx::delete []` takes them back: the inner extents stay
// with the element, the count may be a run-time value, and every object of
// the block is built and destroyed once.

static made: i32 = 0
static gone: i32 = 0

class Cell {
    pub var x: i32
    pub fn Cell(self) { made += 1; self.x = made }
    @copy fn Cell(self, const other: Self) = delete
    fn op finally(self) { gone += 1 }
}

fn cells(n: usize) -> unsafe *[Cell; 3] { return @cxx::new [[Cell; 3]; n] }

fn <T> rows(n: usize) -> unsafe *[T; 2] { return @cxx::new [[T; 2]; n] }

fn main() -> i32 {
    var unsafe *p = cells(2)
    if made != 6 || (*p)[2].x != 3 || (*(p + 1))[0].x != 4 { return 1 }
    @cxx::delete [] p
    if gone != 6 { return 2 }

    var unsafe *q = @cxx::new [[[i32; 3]; 4]; 2]
    (*(q + 1))[3][2] = 5
    if (*(q + 1))[3][2] != 5 || (q + 1) as usize - q as usize != 48 { return 3 }
    @cxx::delete [] q

    var unsafe *r = rows<Cell>(5)
    if made != 16 { return 4 }
    @cxx::delete [] r
    if gone != 16 { return 5 }
    return 42
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
