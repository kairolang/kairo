// An array read from a field or an element, of an `eval` constant, of an eval
// fn's result or of a value parameter, is an array argument like a list is.
struct Cfg {
    var data: [i32; 2]
    var rows: [[i32; 2]; 2]
    var pair: ([i32; 2], bool) = ([0, 0], false)
}

struct <T> Row { var cells: [T; 2] }

pub class Made {
    pub var data: [i32; 2]
    eval fn Made(self, a: i32) {
        self.data[0] = a
        self.data[1] = a + 1
    }
}

eval fn made(a: i32) -> Made { return Made(a) }

eval CFG: Cfg             = Cfg { data: [1, 2], rows: [[3, 4], [5, 6]], pair: ([7, 8], true) }
eval GRID: [[i32; 2]; 2]  = [[1, 2], [3, 9]]
eval MADE: Made           = made(10)

class <eval A: [i32; 2]> Table {
    fn Table(self) { }
    fn sum(const self) -> i32 { return A[0] + A[1] }
    fn at(const self, i: usize) -> i32 { return A[i] }
}

class <T, eval A: [T; 2]> Typed {
    fn Typed(self) { }
    fn last(const self) -> T { return A[1] }
}

class <T, eval V: T> Any {
    fn Any(self) { }
    fn get(const self) -> T { return V }
}

class <eval G: [[i32; 2]; 2]> Corner {
    fn Corner(self) { }
    fn get(const self) -> i32 { return G[1][1] }
}

fn <eval C: Cfg> data() -> Table<C.data> { return Table<C.data>() }
fn <eval C: Cfg> row() -> i32 { return Table<C.rows[1]>().sum() + Corner<C.rows>().get() }
fn <eval M: Made> object() -> i32 { return Table<M.data>().at(1) }
fn <eval G: [[i32; 2]; 2], eval I: usize> picked() -> i32 { return Table<G[I]>().sum() }
fn <T, eval R: Row<T>> cells() -> T { return Typed<T, R.cells>().last() }
fn <eval C: Cfg> any() -> i32 { return Any<i32, C.data[0]>().get() + Typed<i32, C.data>().last() }
fn <eval A: [i32; 2]> total() -> i32 { return A[0] + A[1] }

fn main() -> i32 {
    // one type for equal values
    var a: Table<[1, 2]> = Table<CFG.data>()
    var b: Table<[1, 2]> = data<CFG>()
    var c: Table<[3, 9]> = Table<GRID[1]>()
    var d: Table<[7, 8]> = Table<CFG.pair.0>()
    var r                = a.sum() + b.sum() + c.sum() + d.sum() // 3 + 3 + 12 + 15
    r += row<CFG>()                                              // 11 + 6
    r += Table<MADE.data>().sum() + Table<made(1).data>().sum()   // 21 + 3
    r += object<MADE>() + object<Made(4)>()                       // 11 + 5
    r += picked<GRID, 0>()                                       // 3
    r += cells<i32, Row<i32> { cells: [1, 4] }>()                // 4
    r += any<CFG>()                                              // 1 + 2
    r += total<CFG.data>()                                       // 3
    return r                                                     // 103
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 103
