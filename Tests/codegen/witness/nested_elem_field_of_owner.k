// witness/nested_elem_field_of_owner.k -- exit 42
// Vectors of a nested class, of a pointer to one and of a move-only nested
// class with a destructor, held as fields of the class that nests them. The
// Copyable specialization for `unsafe *Outer::A` names Outer::A, so it is
// written after Outer is complete; Outer's own definition holds the vectors
// but needs no witness. Push, read, drop: 3 + 4 + 5 read, then 10 + 20
// counted by D's destructor when the fields go.
class Outer {
    pub static drops: i32 = 0

    pub class A {
        pub var n: i32 = 0
        fn A(self, n: i32) { self.n = n }
    }

    pub class D {
        pub var n: i32 = 0
        fn D(self, n: i32) { self.n = n }
        @move fn D(self, other: Self) = default
        fn op finally(self) { Outer::drops += self.n }
    }

    pub var xs: [Outer::A]
    pub var ps: [unsafe *Outer::A]
    pub var ds: [Outer::D]

    fn Outer(self) { }
}

fn run() -> i32 {
    var o = Outer()
    var a = Outer::A(5)
    o.xs.push(Outer::A(3))
    o.xs.push(Outer::A(4))
    o.ps.push(unsafe &a)
    o.ds.push(Outer::D(10))
    o.ds.push(Outer::D(20))
    return o.xs[0].n + o.xs[1].n + unsafe (o.ps[0]->n)
}

fn main() -> i32 {
    var r = run()
    return r + Outer::drops
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
