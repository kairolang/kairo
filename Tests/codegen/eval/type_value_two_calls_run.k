// Two calls of an `eval fn` in one value of a type have no order to keep:
// the compiler runs them. In a generic body they stay calls until the
// instance, in a local's type, a signature, a field, an alias and a value
// argument alike.

eval fn same(x: usize) -> usize {
    return x
}

class <eval N: usize> Buf {
    pub var d: [i32; N]
    fn Buf(self) { }
    fn cap(const self) -> usize {
        return N
    }
}

struct <eval N: usize> Row { pub var d: [i32; same(N) + same(1)] }
type <eval N: usize> Pair = [i32; same(N) * same(2)]

fn <eval N: usize> local() -> i32 {
    var a: [i32; same(N) + same(N)]
    a[1] = 4
    return a[1] + (a.size() as i32)
}

fn <eval N: usize> made() -> Buf<same(N) + same(N)> {
    return Buf<same(N) + same(N)>()
}

fn <eval N: usize> size_of(const x: Pair<N>) -> i32 {
    return x.size() as i32
}

fn main() -> i32 {
    if local<1>() != 6 {
        return 1
    }

    if made<2>().cap() != 4 {
        return 2
    }

    var r = Row<2>()
    if r.d.size() != 3 {
        return 3
    }

    var p: Pair<3>
    return if (size_of<3>(p) == 6) => 0 else => 4
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
