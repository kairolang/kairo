// witness/nested_elem_local.k -- exit 42
// Vectors of nested classes as locals of a free function. Push, read, drop
// as in nested_elem_field_of_owner.k.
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

fn run() -> i32 {
    var a = Outer::A(5)
    var xs: [Outer::A] = []
    var ps: [unsafe *Outer::A] = []
    var ds: [Outer::D] = []
    xs.push(Outer::A(3))
    xs.push(Outer::A(4))
    ps.push(unsafe &a)
    ds.push(Outer::D(10))
    ds.push(Outer::D(20))
    return xs[0].n + xs[1].n + unsafe (ps[0]->n)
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
