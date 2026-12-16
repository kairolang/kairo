// boxext.k: the Kairo side of box_main.cpp and use.cc. Statics of two
// instances' blocks with one name, a generic block's, and a partial
// target's.

pub class <T> Box {
    pub var v: T

    pub fn Box(self, v: T) {
        self.v = v
    }
}

extend Box<i32> {
    pub static fn make(x: i32) -> i32 {
        return x + 104
    }
}

extend Box<i16> {
    pub static fn make(x: i16) -> i32 {
        return 201 + (x as i32)
    }
}

extend <K> Box<K> {
    pub static fn id(x: K) -> K {
        return x
    }
}

extend <X> Box<*X> {
    pub static fn load(p: *X) -> X {
        return *p
    }
}

pub fn kairo_side() -> i32 {
    return Box<i16>::make(3)
}
