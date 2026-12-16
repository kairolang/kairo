// `as` to a C++ container copies each element, so it exists only for
// elements that are `Copyable`; a move-only element type has `into_cxx()`
// and no `as`. Sema checks the bound of the extension member at the cast, so
// the error is SC162E at the use, with the unmet `Copyable` in its message;
// it does not name `into_cxx`.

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
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK: as_needs_copyable.k:36:13: error [SC162E]: 'Tok' does not conform to 'Copyable'
// CHECK: as_needs_copyable.k:37:13: error [SC162E]: 'Tok' does not conform to 'Copyable'
// CHECK: as_needs_copyable.k:38:13: error [SC162E]: 'Tok' does not conform to 'Copyable'
