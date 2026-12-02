// witness/nested_elem_field_of_sibling.k -- exit 42
// The vectors sit in Outer::B, a class nested beside their element types:
// B is part of Outer's definition, so the element witnesses that name
// Outer::A come after Outer. Push, read, drop as in
// nested_elem_field_of_owner.k.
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

    pub class B {
        pub var xs: [Outer::A]
        pub var ps: [unsafe *Outer::A]
        pub var ds: [Outer::D]

        fn B(self) { }
    }
}

fn run() -> i32 {
    var b = Outer::B()
    var a = Outer::A(5)
    b.xs.push(Outer::A(3))
    b.xs.push(Outer::A(4))
    b.ps.push(unsafe &a)
    b.ds.push(Outer::D(10))
    b.ds.push(Outer::D(20))
    return b.xs[0].n + b.xs[1].n + unsafe (b.ps[0]->n)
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
