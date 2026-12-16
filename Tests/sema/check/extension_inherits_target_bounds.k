// An extension of a bounded generic class inherits the class's bounds for
// the parameters it binds to the class's: `extend <K> Box<K>` of `class <T
// impl Loud> Box` applies only to instances whose K conforms, so K may call
// Loud's members and `Box<K>` is no unmet bound in it. Renamed and reordered
// parameters, a class bounded by its `requires` clause or by `derives`, an
// extension that adds a bound of its own, operators and statics. A parameter
// the target binds to anything else inherits nothing: `extend <X> Box<*X>`
// and `extend Box<Dog>` are plain extensions, and a class parameter with no
// bound gives none (R051E on Q below). A use on an instance that does not
// conform is extension_inherited_bound_unmet_use.k.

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
    pub var z: i32 = 0
}

class <T impl Loud> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}

extend <K> Box<K> {
    fn twice(self) -> i32 = self.v.loud() * 2

    fn again(self) -> i32 {
        var b: *Box<K>  = &self
        var c: *Box<K>? = null
        return b->v.loud()
    }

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
    fn base(self) -> *Base = self.p
    fn z(self) -> i32 = self.p->z
}

class <A impl Loud, B> Half {
    pub var a: A
    pub var b: B
    pub fn Half(self, a: A, b: B) {
        self.a = a
        self.b = b
    }
}

extend <P, Q> Half<P, Q> {
    fn first(self) -> i32 = self.a.loud()
    fn second(self) -> i32 = self.b.loud()
}

extend <X> Box<*X> {
    fn held(self) -> *X = self.v
}

class Dog impl Loud {
    pub fn loud(const self) -> i32 = 3
}

extend Box<Dog> {
    fn dog(self) -> i32 = self.v.loud()
}

fn main() -> i32 {
    var b = Box<Dog>(Dog())
    return b.twice() + b.again() + Box<Dog>::of(Dog()) + (b + 1) + b.dog() - 23
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:100:37: error [R051E]: 'Q' has no members, so 'loud' cannot be resolved
// DIAG: {{.*}}:98:12: note [R051N]: 'Q' is declared with no bound; add 'impl <Interface>' to give it members
