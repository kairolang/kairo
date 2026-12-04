// A type alias an `extend` block declares, named through an instance in a
// type path, belongs only to the instances the block's target matches:
// `extend <T> Wrap<Box<T>>` gives `Wrap<Box<i32>>::U` (T is i32) and
// nothing to `Wrap<i32>`; `extend <P> Store<*P>` gives `Store<*u8>::G` and
// nothing to `Store<i32>`; `extend Wrap<Seq>` gives nothing to `Wrap<i32>`.
// A miss is R025E. The block's bounds are checked at the use, as at a call
// of one of its methods: `Bag<i32>::G` with `extend <T impl Named> Bag<T>`
// is SC162E at the member.
interface Named {
    fn name(self) -> i32
}

class Good {
    pub fn Good(self) { }

    pub fn name(self) -> i32 { return 1 }
}

struct <T> Box {
    var value: T
}

struct <T> Wrap {
    var inner: T
}

struct <T> Store {
    var slot: T
}

struct <T> Bag {
    var item: T
}

struct Seq { }

extend <T> Wrap<Box<T>> {
    type U = T
}

extend <P> Store<*P> {
    type G = P
}

extend Wrap<Seq> {
    type Alias = u8
}

extend <T impl Named> Bag<T> {
    type G = T
}

type WB = Wrap<Box<i64>>

fn <T, U> same() -> i32 requires __builtin_is_same<T, U>() {
    return 0
}

fn main() -> i32 {
    var a = same<Wrap<Box<i32>>::U, i32>()
    var b = same<WB::U, i64>()
    var c = same<Store<*u8>::G, u8>()
    var d = same<Bag<Good>::G, Good>()
    var e = same<Wrap<Seq>::Alias, u8>()
    var u: Wrap<i32>::U = 1                       // [pattern]
    var s: Store<i32>::G = 2                      // [pointer]
    var o: Wrap<i32>::Alias = 3                   // [other]
    var g: Bag<i32>::G = 4                        // [bound]
    return a + b + c + d + e
}

// --- lit wiring -----------------------------------------------------------
// RUN: sed -e 's|.*// \[pattern\]$||' -e 's|.*// \[pointer\]$||' -e 's|.*// \[other\]$||' -e 's|.*// \[bound\]$||' %s > %t.ok.k
// RUN: %kairo %t.ok.k --type-check-only 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not="error [" --implicit-check-not="warning ["
// OK-NOT: error
//
// RUN: sed -e 's|.*// \[bound\]$||' %s > %t.miss.k
// RUN: { %kairo %t.miss.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MISS --implicit-check-not="error ["
// MISS-DAG: :65:23: error [R025E]: no type named 'U' in 'Wrap'
// MISS-DAG: :66:24: error [R025E]: no type named 'G' in 'Store'
// MISS-DAG: :67:23: error [R025E]: no type named 'Alias' in 'Wrap'
//
// RUN: sed -e 's|.*// \[pattern\]$||' -e 's|.*// \[pointer\]$||' -e 's|.*// \[other\]$||' %s > %t.bound.k
// RUN: { %kairo %t.bound.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BOUND --implicit-check-not="error ["
// BOUND: :68:22: error [SC162E]: 'i32' does not conform to 'Named': no member 'name' with the requirement's signature
// BOUND: :49:9: note [I900N]: required by this bound
