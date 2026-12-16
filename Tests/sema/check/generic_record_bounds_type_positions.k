// A generic body that names a bounded generic record at one of its own
// parameters in a type position needs that parameter's bounds to grant the
// record's, as constructing it does (generic_record_bounds_forwarded.k): a
// local's declared type, a parameter, a result, a field, behind a pointer or
// a nullable, inside another record's arguments, and a map whose key type
// needs Hash. R051E for an unbounded parameter, R025E for one bounded by
// something else, each where the type is written. A typed anonymous
// initializer is checked through the type it takes.
//
// Granted: the bound itself, a deriving interface, a class-level or a
// member's clause, a partial specialization's own clause, an extension's
// bound. A partial selected by its clause is not a bound of the type: naming
// `Conf<*U>` with an unbounded U is not an error.

interface Loud {
    fn loud(const self) -> i32
}

interface Louder derives Loud {
    fn louder(const self) -> i32
}

interface Other {
    fn other(const self) -> i32
}

class <T impl Loud> Bare {
    pub var n: i32 = 0
}

struct <T impl Loud> Pair {
    var a: T
    var b: T
}

class <T> Wrap {
    pub var n: i32 = 0
}

fn <U> local() -> i32 {
    var b: Bare<U>
    return 0
}

fn <U impl Other> local_other() -> i32 {
    var b: Bare<U>
    return 0
}

fn <U> param(x: *Bare<U>) -> i32 = 0

fn <U> result(x: *Bare<U>?) -> *Bare<U>? = x

fn <U> nested(x: *Wrap<Bare<U>>?) -> i32 = 0

fn <U> anon(u: U) -> i32 {
    var p: Pair<U> = {.a: u, .b: u}
    return 0
}

class <U> Holds {
    pub var f: *Bare<U>? = null
}

fn <K> keyed() -> i32 {
    var m: {K: i32} = {}
    return 0
}

// Granted.
fn <U impl Loud> good(x: *Bare<U>) -> *Bare<U> {
    var b: Bare<U>
    var p: *Pair<U>? = null
    return x
}

fn <U impl Louder> good_derived(x: *Bare<U>) -> i32 = 0

class <V> Held requires V impl Loud {
    pub var f: *Bare<V>? = null
}

class <V> Member {
    pub fn get(self, x: *Bare<V>) -> i32 requires V impl Loud {
        return 0
    }
}

class <T> Conf {
    pub var prim: i32 = 0
}

class <P> Conf<*P> requires P impl Loud {
    pub var part: i32 = 0

    pub fn get(self, x: *Bare<P>) -> i32 = 0
}

fn <U> selects(c: *Conf<*U>) -> i32 = 0

extend <K impl Loud> Wrap<K> {
    fn bare(self, x: *Bare<K>) -> i32 = 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:41:12: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:27:8: note [I900N]: required by this bound
// DIAG: {{.*}}:40:5: note [R051N]: 'U' is declared with no bound
// DIAG: {{.*}}:46:12: error [R025E]: 'Bare' needs 'U' to implement 'Loud'; none of the bounds of 'U' does
// DIAG: {{.*}}:50:18: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:52:19: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:52:33: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:54:24: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:57:12: error [R051E]: 'Pair' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:62:17: error [R051E]: 'Bare' needs 'U' to implement 'Loud'
// DIAG: {{.*}}:66:12: error [R051E]: 'HashMap' needs 'K' to implement 'Hash'
