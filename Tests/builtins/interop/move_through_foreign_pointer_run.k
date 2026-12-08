// `move(*(d + i))` through a C++ container's data() pointer moves the
// element: the source is left in its moved-from state.

ffi "c++" import "vector"

class Tok {
    pub var id: i64

    pub fn Tok(self, id: i64) {
        self.id = id
    }

    @move pub fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = -1
    }
}

fn main() -> i32 {
    var v = cxx::std::vector<Tok>()
    v.reserve(4)
    v.push_back(Tok(7))
    v.push_back(Tok(8))

    var back = cxx::std::vector<Tok>()
    back.reserve(4)
    var bad = 0
    unsafe {
        var unsafe *d = v.data()
        for var i: usize = 0; i < 2; ++i {
            back.push_back(move(*(d + i)))
        }
    }

    if back[0].id != 7 || back[1].id != 8 {
        bad += 1
    }

    if v[0].id != -1 || v[1].id != -1 {
        bad += 2
    }

    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
