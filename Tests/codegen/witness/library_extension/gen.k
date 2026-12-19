// The library half: it sees the extensions of u8, and its generics use them on
// a u8 of their own and on a value of the caller's type.

ffi "c++" import "wrap.h"

import self::ext
import self::show::*

pub fn <T> own_u8(v: T) -> i32 {
    var b: u8 = 1
    return b.show()
}

pub fn <T impl Show> mixed(v: T) -> i32 {
    var b: u8 = 2
    return b.show() + v.show()
}

pub fn <T impl Show> sum(v: [T]) -> i32 {
    var s = 0
    for x in v {
        s += x.show()
    }

    return s
}

pub fn <T impl Show> orelse(v: T?) -> i32 {
    if v? {
        return v.show()
    }

    return 0
}

pub fn <T impl Conv<i64>> widen(v: T) -> i64 {
    return v.conv()
}

pub class <T impl Show> Holder {
    pub var v: T
    pub fn Holder(self, v: T) {
        self.v = v
    }

    pub fn get(const self) -> i32 {
        var b: u8 = 3
        return self.v.show() + b.show()
    }
}

extend <T impl Show> Holder<T> {
    pub fn twice(const self) -> i32 {
        return self.get() * 2
    }
}

pub fn <U impl Show> read(const w: Wrap<U>) -> i32 {
    return w.get().show()
}

pub fn <U impl Show> read_typed(const w: Wrap<U>) -> i32 {
    var x: U = w.get()
    return x.show()
}
