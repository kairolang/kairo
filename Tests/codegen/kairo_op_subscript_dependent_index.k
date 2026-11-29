// A Kairo record's `op []` called inside a generic class with an index whose
// type depends on the class's parameter is left to each instance, as a C++
// container's is: the record's operators are emitted as C++ operator members,
// so the spelling as written finds them. A value `op []` reads; a place
// `op []` (returning `*T`) is the element, written through and read back.

ffi "c++" import "vector"

class Grid {
    pub var v: i32
    fn op [] (self, i: usize) -> i32 { return self.v * (i as i32); }
}

class Cells {
    pub var a: i32
    pub var b: i32
    fn op [] (self, i: usize) -> *i32 {
        if i == 0 { return &self.a }
        return &self.b
    }
}

class <T> Holder {
    struct Op {
        var index: usize
        var item:  T
    }

    var ops: cxx::std::vector<Self::Op>

    fn read(self, g: Grid) -> i32 {
        var total: i32 = 0
        for var j: usize = 0; j < self.ops.size(); j++ {
            var at = self.ops[j].index
            total = total + g[at]
        }

        return total
    }

    fn write(self, @inout c: Cells) -> i32 {
        for var j: usize = 0; j < self.ops.size(); j++ {
            var at = self.ops[j].index
            c[at] = 7
        }

        var at0 = self.ops[0].index
        return c[at0] + c.a
    }
}

fn main() -> i32 {
    var h = Holder<i32>()
    var o = Holder<i32>::Op()
    o.index = 1
    h.ops.push_back(o)
    var g = Grid{v: 3}
    var c = Cells{a: 1, b: 2}
    // g[1] = 3; c[1] becomes 7, plus c.a = 1: 8.
    return h.read(g) * 10 + h.write(&c)   // 38
}

// --- lit wiring ---
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not='I003E' --implicit-check-not='internal' --implicit-check-not='error ['
// RUN: %t.exe; test $? -eq 38
