// Member types named through a generic instance written as a qualifier.
// `Node<i32>::Next::Next` reads the second `Next` at the instance the first
// one names (Node<*i32>), as a named intermediate alias does. A type alias
// an `extend` block declares is a member of the extended type in a path:
// a plain struct's (`Seq::A`), each matching instance's for a generic
// extension (`Wrap<i32>::G` is i32), one instance's for an extension of
// that instance (`Wrap<Seq>::Alias`, also via an alias to it). Each is
// compared with the type written out (`same` is SC300E where they differ).
struct <T> Node {
    type Next = Node<*T>
}

type N1 = Node<i32>::Next
type N2 = Node<i32>::Next::Next
type N3 = Node<i32>::Next::Next::Next

struct <T> Wrap {
    var inner: T
}

struct Seq { }

extend Seq {
    type A = i32
}

extend <T> Wrap<T> {
    type G = T
}

extend Wrap<Seq> {
    type Alias = u8
}

type W = Wrap<Seq>

fn <T, U> same() -> i32 requires __builtin_is_same<T, U>() {
    return 0
}

fn main() -> i32 {
    var a = same<N1, Node<*i32>>()
    var b = same<N2, Node<**i32>>()
    var c = same<N3, Node<***i32>>()
    var d = same<N1::Next, N2>()
    var e = same<Seq::A, i32>()
    var f = same<Wrap<i64>::G, i64>()
    var g = same<Wrap<Seq>::Alias, u8>()
    var h = same<W::Alias, u8>()
    var i = same<W::G, Seq>()
    var x: Wrap<Seq>::Alias = 1
    var y: Seq::A = 2
    var z: Wrap<i32>::G = 3
    var wrong = same<Node<i32>::Next::Next, Node<*i32>>()   // [differ]
    return a + b + c + d + e + f + g + h + i + (x as i32) + y + z
}

// --- lit wiring -----------------------------------------------------------
// RUN: sed 's|.*// \[differ\]$||' %s > %t.k
// RUN: %kairo %t.k --type-check-only 2>&1 | %FileCheck %s --allow-empty --check-prefix=OK --implicit-check-not="error [" --implicit-check-not="warning ["
// OK-NOT: error
// The chain is read at each step's instance, so the wrong spelling differs.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIFFER --implicit-check-not="error [R025E]"
// DIFFER: qualifier_instance_members.k:54:17: error [SC300E]: 'same<Node<**i32>, Node<*i32>>' cannot be used: its 'requires' clause does not hold
