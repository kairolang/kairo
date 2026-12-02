// A generic body that constructs a bounded generic record at one of its
// own parameters (`Box<U>(u)`, `Bare<U>()`, `Pair<U>{ .. }`, `@create
// Box<U>(u)`, through an alias too) needs that parameter's bounds to grant
// the record's, as a call to a bounded generic function does
// (forwarded_bounds.k): R051E for an unbounded parameter, R025E for one
// bounded by something else. A bound granted directly, through a deriving
// interface, by a member's clause or by the record's own parameters is
// accepted.

interface Loud {
    fn loud(const self) -> i32
}

interface Louder derives Loud {
    fn louder(const self) -> i32
}

interface Other {
    fn other(const self) -> i32
}

class <T impl Loud> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn again(self) -> Box<T> = Box<T>(self.v)
}

class <T impl Loud> Bare {
    pub var n: i32 = 0
}

struct <T impl Loud> Pair {
    var a: T
    var b: T
}

type <T> Alias = Box<T>

fn <U> make(u: U) -> i32 {
    var b = Box<U>(u)
    return 0
}

fn <U impl Other> make_other(u: U) -> i32 {
    var b = Box<U>(u)
    return 0
}

fn <U> make_bare() -> i32 {
    var b = Bare<U>()
    return b.n
}

fn <U> make_pair(u: U) -> i32 {
    var p = Pair<U> { a: u, b: u }
    return 0
}

fn <U> make_alias(u: U) -> i32 {
    var b = Alias<U>(u)
    return 0
}

fn <U> make_created(u: U) -> i32 {
    var b = @create Box<U>(u)
    return 0
}

// Granted: the bound itself, a deriving interface, a member's clause.
fn <U impl Loud> good(u: U) -> i32 {
    var b = Box<U>(u)
    var c = Bare<U>()
    var p = Pair<U> { a: u, b: u }
    return b.v.loud()
}

fn <U impl Louder> good_derived(u: U) -> i32 {
    var b = Box<U>(u)
    return b.v.loud()
}

class <V> Holder {
    pub fn make(self, v: V) -> i32 requires V impl Loud {
        var b = Box<V>(v)
        return b.v.loud()
    }
}

class Dog impl Loud {
    pub fn loud(const self) -> i32 = 1
}

fn main() -> i32 {
    var b = Box<Dog>(Dog())
    return good(Dog()) + b.v.loud()
}

class Base impl Loud {
    pub fn loud(const self) -> i32 = 1
}

// Granted inside an extension by its own bound, and by a `derives` bound.
extend <K impl Loud> Box<K> {
    fn dup(self) -> Box<K> = Box<K>(self.v)
}

fn <U derives Base> via_base(u: U) -> i32 = Box<U>(u).v.loud()

fn <U> created_bare() -> i32 {
    var b = @create Bare<U>()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:43:13: error [R051E]: 'Box' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:22:8: note [I900N]: required by this bound
// DIAG: {{.*}}:42:5: note [R051N]: 'U' is declared with no bound
// DIAG: {{.*}}:48:13: error [R025E]: 'Box' needs 'U' to implement 'Loud'; none of the bounds of 'U' does
// DIAG: {{.*}}:53:13: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:58:13: error [R051E]: 'Pair' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:63:13: error [R051E]: 'Box' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:68:13: error [R051E]: 'Box' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:113:21: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
