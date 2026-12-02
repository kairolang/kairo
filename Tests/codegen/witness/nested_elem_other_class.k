// witness/nested_elem_other_class.k -- exit 42
// Vectors of nested classes as fields of a class outside their owner. Push,
// read, drop as in nested_elem_field_of_owner.k.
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
}

class Other {
    pub var xs: [Outer::A]
    pub var ps: [unsafe *Outer::A]
    pub var ds: [Outer::D]

    fn Other(self) { }
}

fn run() -> i32 {
    var o = Other()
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
