// witness/nested_elem_pointer_shapes.k -- exit 3
// More element types whose Copyable specialization names a nested class:
// a pointer spelled through `Self::`, a nullable pointer, and a pointer to a
// class two levels down. Each vector is a field inside the outermost owner,
// so each specialization comes after that owner is complete.
class Outer {
    pub struct Seg {
        pub var n: i32 = 0
    }

    pub class Mid {
        pub class A {
            pub var n: i32 = 0
        }

        pub var ps: [unsafe *Outer::Mid::A]

        fn Mid(self) { }
    }

    pub var segs: [unsafe *Self::Seg]
    pub var opt:  [(*Outer::Seg)?]
    pub var mid:  Outer::Mid

    fn Outer(self) { }
}

fn main() -> i32 {
    var o = Outer()
    var s = Outer::Seg()
    o.segs.push(unsafe &s)
    o.opt.push(null)
    o.mid.ps.push(&null)
    return (o.segs.size() + o.opt.size() + o.mid.ps.size()) as i32
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 3
