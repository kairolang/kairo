// `@cxx::new T(args)` and `@create T(args)` of a type parameter are pointers
// to T, built by the constructor the bound asks for.

static live: i32 = 0

class Cell {
    pub var x: i32
    pub fn Cell(self) { self.x = 1; live += 1 }
    pub fn Cell(self, a: i32, b: i32) { self.x = a + b; live += 1 }
    @copy fn Cell(self, const other: Self) = delete
    fn op finally(self) { live -= 1 }
}

interface Zero { fn Zero(self) }
interface Two { fn Two(self, a: i32, b: i32) }

struct Pair {
    pub var a: i32 = 7
}

fn <T impl Zero> none() -> unsafe *T { return @cxx::new T() }
fn <T impl Two> two(a: i32, b: i32) -> unsafe *T { return @cxx::new T(a, b) }
fn <T impl Two> safe(a: i32, b: i32) -> *T { return @create T(a, b) }

fn <T impl Zero> scoped() -> i32 {
    var unsafe *p = @cxx::new T()
    var n = live
    @cxx::delete p
    return n
}

class <T impl Two> Maker {
    pub fn Maker(self) {}
    pub fn make(const self, a: i32) -> unsafe *T { return @cxx::new T(a, a) }
}

fn main() -> i32 {
    var unsafe *a = none<Cell>()
    var unsafe *b = two<Cell>(2, 3)
    var *c = safe<Cell>(4, 5)
    var m = Maker<Cell>()
    var unsafe *d = m.make(10)
    var unsafe *e = none<Pair>()
    if a->x != 1 || b->x != 5 || c->x != 9 || d->x != 20 || e->a != 7 { return 1 }
    if live != 4 { return 2 }
    @cxx::delete a
    @cxx::delete b
    @destroy c
    @cxx::delete d
    @cxx::delete e
    if live != 0 { return 3 }
    if scoped<Cell>() != 1 || live != 0 { return 4 }
    return 42
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
