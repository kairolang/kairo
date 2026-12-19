// XFAIL: *
// A runtime-shaped struct is an ordinary type: a user's own generic
// container holds it by value, `[Msg]` is the ordinary vector, and neither
// the container nor the caller does anything special for it. Two objects of
// one type differ in size. Waits on a runtime-shaped struct being
// declarable and usable by value: today the declaration is refused.

struct Msg {
    var len: usize
    var data: [u8; len]
}

class <T> MyVec {
    var p: unsafe *T
    var n: usize

    fn MyVec(self) {
        var unsafe *raw = @alloc(size: 64 * sizeof T, align: 16)
        self.p = unsafe (raw as unsafe *T)
        self.n = 0
    }

    fn push(self, x: T) {
        unsafe {
            self.p[self.n] = x
        }

        self.n = self.n + 1
    }

    fn at(self, i: usize) -> *T {
        unsafe {
            return &self.p[i]
        }
    }

    fn size(const self) -> usize {
        return self.n
    }
}

fn main() -> i32 {
    var v = MyVec<Msg>()
    v.push(Msg { len: 3, data: [1u8; 3] })
    v.push(Msg { len: 900, data: [2u8; 900] })
    if v.size() != 2 { return 1 }
    if v.at(0)->len != 3 || v.at(1)->len != 900 { return 2 }
    if v.at(1)->data[899] != 2 { return 3 }

    var w: [Msg]
    w.push(Msg { len: 2, data: [7u8; 2] })
    w.push(Msg { len: 5, data: [8u8; 5] })
    if w.size() != 2 || w[1].len != 5 { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
