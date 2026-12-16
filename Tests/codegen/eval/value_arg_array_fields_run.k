// A value of a record with an `eval` constructor and an array field is a value
// argument whatever decides the array's length or element: a value parameter,
// an expression over one, a `T` that is itself an array. Equal values are one
// type.

class <eval N: usize> Table {
    pub var data: [i32; N]
    eval fn Table(self, base: i32) {
        for var i: usize = 0; i < N; ++i {
            self.data[i] = base + i as i32
        }
    }
}

struct <eval N: usize> Row {
    pub var data: [i32; N]
    pub var z:    i32
    eval fn Row(self, base: i32) {
        for var i: usize = 0; i < N; ++i {
            self.data[i] = base + i as i32
        }

        self.z = base
    }
}

class <T, eval N: usize, eval M: usize> Grid {
    pub var tag:  u8
    pub var g:    [[T; M]; N]
    pub var tail: [T; N + 1]
    pub var last: T
    eval fn Grid(self, b: T, c: T) {
        self.tag = 1
        for var i: usize = 0; i < N; ++i {
            for var j: usize = 0; j < M; ++j {
                self.g[i][j] = b
            }
        }

        for var i: usize = 0; i < N + 1; ++i {
            self.tail[i] = c
        }

        self.g[1][2] = c
        self.last    = b
    }
}

class <eval N: usize> Outer {
    pub var t: Table<N>
    pub var k: i32
    eval fn Outer(self, t: Table<N>, k: i32) {
        self.t = t
        self.k = k
    }
}

class <T> Pair {
    pub var a: T
    pub var b: T
    eval fn Pair(self, a: T, b: T) {
        self.a = a
        self.b = b
    }
}

struct Empty {
    pub var d: [i32; 0]
    pub var z: i32
    eval fn Empty(self, z: i32) {
        self.z = z
    }
}

class <eval B: Table<3>> OfTable {
    fn OfTable(self) { }
    fn at(const self, i: usize) -> i32 {
        return B.data[i]
    }
}

class <eval B: Table<4> = Table<4>(20)> OfDefault {
    fn OfDefault(self) { }
    fn at(const self, i: usize) -> i32 {
        return B.data[i]
    }
}

fn <eval N: usize, eval B: Row<N>> of_row() -> i32 {
    return B.z * 10 + N as i32
}

fn <eval B: Row<3>> row_last() -> i32 {
    return B.data[2]
}

fn <eval B: Grid<i32, 2, 3>> of_grid() -> i32 {
    return B.g[1][2] * 10 + B.g[1][1] + B.tail[2] * 2 + B.last + B.tag as i32
}

fn <eval B: Outer<2>> of_outer() -> i32 {
    return B.t.data[1] * 10 + B.k
}

fn <eval B: Pair<[i32; 2]>> of_pair() -> i32 {
    return B.a[1] * 10 + B.b[0]
}

fn <eval B: Pair<Table<2>>> of_tables() -> i32 {
    return B.a.data[1] * 10 + B.b.data[0]
}

fn <eval B: Empty> of_empty() -> i32 {
    return B.z
}

fn <eval N: usize> in_body() -> i32 {
    return of_row<N, Row<N>(4)>()
}

fn main() -> i32 {
    var t: OfTable<Table<3>(10)> = OfTable<Table<3>(5 + 5)>()
    if t.at(0) != 10 || t.at(2) != 12 {
        return 1
    }

    if OfDefault<>().at(3) != 23 {
        return 2
    }

    if row_last<Row<3>(7)>() != 9 || of_row<3, Row<3>(7)>() != 73 || of_row<0, Row<0>(6)>() != 60 {
        return 3
    }

    if of_grid<Grid<i32, 2, 3>(5, 7)>() != 95 {
        return 4
    }

    if of_outer<Outer<2>(Table<2>(1), 7)>() != 27 {
        return 5
    }

    if of_pair<Pair<[i32; 2]>([1, 2], [3, 4])>() != 23 {
        return 6
    }

    if of_tables<Pair<Table<2>>(Table<2>(1), Table<2>(5))>() != 25 {
        return 7
    }

    if of_empty<Empty(6)>() != 6 {
        return 8
    }

    if in_body<2>() != 42 {
        return 9
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
