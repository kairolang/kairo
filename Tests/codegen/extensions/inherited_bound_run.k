// An extension of a bounded generic class calls through the bound it
// inherits from the class, compiled and run: a method, a static, an
// operator, renamed and reordered parameters, a class bounded by its
// `requires` clause, a `derives` bound (upcast and a base member), and an
// extension that adds a bound of its own.

interface Loud {
    fn loud(const self) -> i32
}

interface Louder derives Loud {
    fn louder(const self) -> i32
}

interface Other {
    fn other(const self) -> i32
}

class Base {
    pub var z: i32 = 7
}

class <T impl Loud> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}

extend <K> Box<K> {
    fn twice(self) -> i32 = self.v.loud() * 2
    static fn of(k: K) -> i32 = k.loud()
    fn op + (const self, o: i32) -> i32 = self.v.loud() + o
}

extend <K impl Louder> Box<K> {
    fn both(self) -> i32 = self.v.loud() + self.v.louder()
}

class <A impl Loud, B impl Other> Duo {
    pub var a: A
    pub var b: B
    pub fn Duo(self, a: A, b: B) {
        self.a = a
        self.b = b
    }
}

extend <Y, X> Duo<X, Y> {
    fn sum(self) -> i32 = self.a.loud() + self.b.other()
}

class <T> Req requires T impl Loud {
    pub var v: T
    pub fn Req(self, v: T) {
        self.v = v
    }
}

extend <M> Req<M> {
    fn get(self) -> i32 = self.v.loud()
}

class <T derives Base> DBox {
    pub var p: *T
    pub fn DBox(self, p: *T) {
        self.p = p
    }
}

extend <D> DBox<D> {
    fn base_z(self) -> i32 {
        var b: *Base = self.p
        return b->z + self.p->z
    }
}

class Dog impl Louder {
    pub fn loud(const self) -> i32 = 3
    pub fn louder(const self) -> i32 = 4
}

class Cat impl Other {
    pub fn other(const self) -> i32 = 5
}

class Kid derives Base { }

fn main() -> i32 {
    var b = Box<Dog>(Dog())
    var d = Duo<Dog, Cat>(Dog(), Cat())
    var r = Req<Dog>(Dog())
    var k = Kid()
    var x = DBox<Kid>(&k)
    // 6 + 3 + 4 + 7 + 8 + 3 + 14 = 45
    var n = b.twice() + Box<Dog>::of(Dog()) + (b + 1) + b.both()
    return n + d.sum() + r.get() + x.base_z() - 45
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
