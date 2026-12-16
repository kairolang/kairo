// The library half of the tests beside it: generics
// whose bodies call an interface through something other than a value typed
// by a bounded parameter.
ffi "c++" import "wrap.h"

pub interface Score {
    fn score(const self) -> i32
}

pub interface AddTo {
    fn add_to(const self, n: i32) -> i32
}

pub interface <T> Into {
    fn into_it(const self) -> T
}

pub interface Source {
    type Item
    fn next(self) -> Self::Item?
}

pub interface Scored {
    type Item impl Score
    fn get(const self) -> Self::Item
}

extend i32 impl Score {
    fn score(const self) -> i32 {
        return self
    }
}

extend u8 impl Score {
    fn score(const self) -> i32 {
        return (self as i32) + 100
    }
}

extend i16 impl Score {
    fn score(const self) -> i32 {
        return (self as i32) + 200
    }
}

extend u16 impl Score {
    fn score(const self) -> i32 {
        return (self as i32) + 300
    }
}

extend u32 impl Score {
    fn score(const self) -> i32 {
        return (self as i32) + 400
    }
}

pub class <T impl Copyable> Once {
    var v:    T
    var done: bool = false
    pub fn Once(self, v: T) {
        self.v = v
    }
}

extend <T impl Copyable> Once<T> impl Source {
    type Item = T
    fn next(self) -> T? {
        if self.done {
            return null
        }

        self.done = true
        return self.v.copy()
    }
}

// an associated type only the clause bounds
pub fn <J impl Source> drain(it: J) -> i32 requires J::Item impl Score {
    var sum = 0
    var x   = it.next()
    while x? {
        sum += x.score()
        x = it.next()
    }

    return sum
}

pub class <J impl Source> Drainer requires J::Item impl Score {
    var it: J
    pub fn Drainer(self, it: J) {
        self.it = it
    }

    pub fn one(self) -> i32 {
        var x = self.it.next()
        if x? {
            return x.score()
        }

        return 0
    }
}

pub class <J impl Source> Feed {
    pub var it: J
    pub fn Feed(self, it: J) {
        self.it = it
    }

    pub fn one(self) -> i32 requires J::Item impl Score {
        var x = self.it.next()
        if x? {
            return x.score()
        }

        return 0
    }
}

extend <J impl Source> Feed<J> requires J::Item impl Score {
    pub fn two(self) -> i32 {
        return self.one() + self.one()
    }
}

// a call that goes through the one above: the row is the inner instance's
pub fn <J impl Source> drain_twice(a: J, b: J) -> i32 requires J::Item impl Score {
    return drain(a) + drain(b)
}

// a C++ template's member, whose result only the instance types
pub fn <U impl Score> read(const w: Wrap<U>) -> i32 {
    return w.get().score()
}

pub fn <U impl Score> read_ptr(const w: Wrap<U>) -> i32 {
    return w.at().score() + w.at()->score()
}

pub fn <U impl Score> read_local(const w: Wrap<U>) -> i32 {
    var x = w.get()
    return x.score()
}

// a bound with an argument, and one an `eval if` grants
pub fn <U impl Into<i64>> read_into(const w: Wrap<U>) -> i64 {
    return w.get().into_it()
}

pub fn <U> read_if(const w: Wrap<U>) -> i32 {
    eval if U impl Score {
        return w.get().score()
    } else {
        return -1
    }
}

pub fn <A impl Score, B impl AddTo> both(const a: Wrap<A>, const b: Wrap<B>) -> i32
  requires B impl Score {
    return b.get().add_to(a.get().score()) + b.get().score()
}

pub fn <S impl Scored> read_item(const s: S, const w: Wrap<S::Item>) -> i32 {
    return s.get().score() + w.get().score()
}

pub class <U> Held {
    var w: Wrap<U>
    pub fn Held(self, v: U) {
        self.w = Wrap<U>(v)
    }

    pub fn read(const self) -> i32 requires U impl Score {
        return self.w.get().score()
    }
}

extend <U impl Score> Held<U> {
    pub fn read_ext(const self) -> i32 {
        return self.w.get().score() + 1
    }
}
