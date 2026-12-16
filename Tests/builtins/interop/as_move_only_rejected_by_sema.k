// `as` to a C++ container copies each element, so it exists only for
// elements that are `Copyable` (a move-only element type has `into_cxx()`
// and no `as`): Sema refuses the cast at the use, naming the bound, with a
// note at the library's extension that declares it, and does not leave it
// to clang's error at the conversion in the library. A copyable element
// converts.

ffi "c++" import "vector"
ffi "c++" import "unordered_map"
ffi "c++" import "unordered_set"

class Tok impl Hash {
    pub var id: i64

    pub fn Tok(self, id: i64) {
        self.id = id
    }

    @move pub fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = -1
    }

    pub fn op == (const self, const o: Tok) -> bool {
        return self.id == o.id
    }

    fn hash(const self, @inout h: Hasher) {
        h.write_usize(self.id as usize)
    }
}

fn main() -> i32 {
    var v = Vector<Tok>()
    var m = HashMap<Tok, i32>()
    var s = HashSet<Tok>()
    var a = v as cxx::std::vector<Tok>
    var b = m as cxx::std::unordered_map<Tok, i32>
    var c = s as cxx::std::unordered_set<Tok>

    var vi = Vector<i32>()
    var mi = HashMap<i32, i32>()
    var si = HashSet<i32>()
    var d  = vi as cxx::std::vector<i32>
    var e  = mi as cxx::std::unordered_map<i32, i32>
    var f  = si as cxx::std::unordered_set<i32>
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: as_move_only_rejected_by_sema.k:37:13: error [SC162E]: 'Tok' does not conform to 'Copyable'
// CHECK: cxx_containers.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: required by this bound
// CHECK: as_move_only_rejected_by_sema.k:38:13: error [SC162E]: 'Tok' does not conform to 'Copyable'
// CHECK: cxx_containers.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: required by this bound
// CHECK: as_move_only_rejected_by_sema.k:39:13: error [SC162E]: 'Tok' does not conform to 'Copyable'
// CHECK: cxx_containers.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: required by this bound
