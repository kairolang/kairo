// The interface and the conformers of the tests that ask `T impl Shape` from
// another file: the fits and misfits of `area`, and two members that are not
// public with the `impl` in this file.

pub interface Shape {
    fn area(const self) -> i32
}

pub class FarFits {
    pub fn area(const self) -> i32 {
        return 7
    }

    pub fn FarFits(self) { }
}

pub class FarMut {
    pub fn area(self) -> i32 {
        return 7
    }

    pub fn FarMut(self) { }
}

pub class FarPriv {
    priv fn area(const self) -> i32 {
        return 7
    }

    pub fn FarPriv(self) { }
}

pub class FarPlain {
    fn area(const self) -> i32 {
        return 7
    }

    pub fn FarPlain(self) { }
}

pub class FarWide {
    pub fn area(const self) -> i64 {
        return 7
    }

    pub fn FarWide(self) { }
}

pub class FarMore {
    pub fn area(const self, n: i32) -> i32 {
        return 7
    }

    pub fn FarMore(self) { }
}

pub class FarFixed {
    pub static fn area() -> i32 {
        return 7
    }

    pub fn FarFixed(self) { }
}

pub class FarNone {
    pub fn FarNone(self) { }
}

pub class FarOwn impl Shape {
    priv fn area(const self) -> i32 {
        return 7
    }

    pub fn FarOwn(self) { }
}

pub class FarOwnPlain impl Shape {
    fn area(const self) -> i32 {
        return 7
    }

    pub fn FarOwnPlain(self) { }
}

// Asked in the file of the types too: one instance, one answer.
pub fn <T> far_answer(const x: T) -> i32 {
    eval if T impl Shape {
        return x.area()
    }

    return 0
}

pub fn far_plain() -> i32 {
    return far_answer(FarPlain())
}
