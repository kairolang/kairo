// A generic argument that starts with `(` is a grouped or tuple type when
// its contents parse as a type, and a value expression otherwise. The same
// holds in type position, in expression position and in a specialization's
// argument pattern. Each value below is checked by the type it names: an
// `Arr<3>` accepts it only if the argument folded to 3.

class <eval N: usize> Arr {
    var data: [i32; N]
}

class <> Arr<(2 + 1)> {
    var tag: i32
}

class <T> Box {
    var v: T
}

fn <eval N: usize> width() -> usize {
    return N
}

fn main() -> i32 {
    // type position
    var a: Arr<(2 + 1)>
    var a3: Arr<3> = a
    var b: Arr<(2) + 1>
    var b3: Arr<3> = b
    var c: Arr<((2 + 1) * 2)>
    var c6: Arr<6> = c

    // expression position
    var d = Arr<(2 + 1)>()
    var d3: Arr<3> = d
    var e = Arr<((2 + 1) * 2)>()
    var e6: Arr<6> = e
    var w = width<(2 + 1)>()

    // the specialization's pattern held a value: Arr<3> has its `tag`
    var t: i32 = a.tag

    // a parenthesized type stays a type
    var p: Box<(*i32)?>
    var pv: (*i32)? = p.v
    var q: Box<(i32, f64)>
    var qv: (i32, f64) = q.v
    var g = Box<(i32)>()
    var gv: i32 = g.v
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
