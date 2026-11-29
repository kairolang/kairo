// `v[at]` on a concrete C++ vector inside a generic class, where `at` has a
// type that depends on the class's parameter (a field of an element of
// `vector<Self::Op>`), is left to `operator[]` in each instance. It does not
// ICE in EmitIR: the store and the reads, through the vector and through a
// const copy, go out as written and run.

ffi "c++" import "vector"

class <T> Rewriter {
    struct Op {
        var index: usize
        var item:  T
    }

    var ops: cxx::std::vector<Self::Op>

    fn apply(self, n: usize) -> usize {
        var decides: cxx::std::vector<usize>
        decides.resize(n, 0)
        for var j: usize = 0; j < self.ops.size(); j++ {
            var at = self.ops[j].index
            if at < n {
                decides[at] = j + 1
            }
        }

        const view = decides
        var sum: usize = 0
        for var j: usize = 0; j < self.ops.size(); j++ {
            var at = self.ops[j].index
            sum = sum + view[at] + decides[at]
        }

        return sum
    }
}

fn main() -> i32 {
    var r = Rewriter<i32>()
    var o = Rewriter<i32>::Op()
    o.index = 1
    r.ops.push_back(o)
    return r.apply(3) as i32   // decides[1] = 1, read twice: 2
}

// --- lit wiring ---
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not='I003E' --implicit-check-not='internal' --implicit-check-not='error ['
// RUN: %t.exe; test $? -eq 2
