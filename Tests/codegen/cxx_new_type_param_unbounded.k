// `@cxx::new T(args)` and `@create T(args)` where no bound of T declares a
// constructor: the compiler answers without crashing. Whether the body is
// accepted is not asserted here.

class Cell {
    pub var x: i32
    pub fn Cell(self) { self.x = 1 }
    pub fn Cell(self, a: i32, b: i32) { self.x = a + b }
}

fn <T> none() -> unsafe *T { return @cxx::new T() }
fn <T> two(a: i32, b: i32) -> unsafe *T { return @cxx::new T(a, b) }
fn <T> safe(a: i32, b: i32) -> *T { return @create T(a, b) }

fn main() -> i32 {
    var unsafe *a = none<Cell>()
    var unsafe *b = two<Cell>(2, 3)
    var *c = safe<Cell>(4, 5)
    @cxx::delete a
    @cxx::delete b
    @destroy c
    return 0
}

// --- lit wiring ---
// RUN: %kairo %s -c -o %t.o; test $? -le 1
