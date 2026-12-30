/// How many objects there have been, made or copied: each has a number of its
/// own, and `ends` counts the times the destructor ran on it
pub var objects: i32       = 0
pub var made:    i32       = 0
pub var ends:    [i32; 64] = [0; 64]

pub fn each_ended_once() -> bool {
    for var i: i32 = 0; i < objects; ++i {
        if ends[i as usize] != 1 {
            return false
        }
    }

    return true
}

pub class Held {
    pub var n:  i32
    pub var id: i32
    pub fn Held(self, n: i32) {
        self.n   = n
        self.id  = objects
        objects += 1
        made    += 1
    }

    @copy
    fn Held(self, const other: Self) {
        self.n   = other.n
        self.id  = objects
        objects += 1
    }

    fn op finally(self) {
        ends[self.id as usize] += 1
    }
}

pub class Bad {
    pub var what: Held
    pub fn Bad(self, n: i32) {
        self.what = Held(n)
    }
}

pub fn <T> raise(a: T) panic(Bad) -> T {
    var h = Held(1)
    panic Bad(h.n + 6)
}

pub fn <T> mid(a: T) panic(Bad) -> T {
    var h = Held(2)
    return raise(a)
}

pub fn <T> catches(a: T) -> T {
    var h = Held(3)
    return try mid(a) catch e: Bad => a
}

pub fn <T> top(a: T) -> T {
    return catches(a)
}
