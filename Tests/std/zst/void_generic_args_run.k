// `void` is an argument for any unbounded type parameter: a hash map value,
// a tuple member, a user class's field and a user's own heap vector that
// does pointer arithmetic over `sizeof T`, with no code in them for it.

class <T> Box {
    var v: T

    fn Box(self, x: T) {
        self.v = x
    }

    fn get(self) -> T {
        return self.v
    }
}

class <T> MyVec {
    var p: unsafe *T
    var n: usize

    fn MyVec(self) {
        var unsafe *raw = @alloc(size: 8 * sizeof T + 8, align: 8)
        self.p = unsafe (raw as unsafe *T)
        self.n = 0
    }

    fn push(self, x: T) {
        unsafe {
            self.p[self.n] = x
        }

        self.n = self.n + 1
    }

    fn at(const self, i: usize) -> T {
        unsafe {
            return self.p[i]
        }
    }

    fn size(const self) -> usize {
        return self.n
    }
}

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var m: {u32: void}
    m.insert(1, ())
    m.insert(2, ())
    if m.size() != 2 || !(1 in m) { return 1 }

    var t: (void, i32) = ((), 5)
    if t.1 != 5 { return 2 }

    var b = Box<void>(())
    b.get()

    var v = MyVec<void>()
    v.push(())
    v.push(())
    v.at(1)
    if v.size() != 2 { return 3 }

    var u = id(())
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
