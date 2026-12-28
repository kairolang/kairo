// The places that hold an interface: module scope, a taken 'eval if' there,
// a module block, an 'extend' block, the builtin library and an imported module. A class local
// to a function conforms to a module-scope one.

import shapes

interface Named {
    fn id(const self) -> i32
}

eval if true {
    interface Folded {
        fn folded(const self) -> i32
    }
}

module geo {
    pub interface Area {
        fn area(const self) -> i32
    }
}

struct Holder {
    var x: i32
}

extend Holder {
    pub interface Inner {
        fn inner(self) -> i32
    }
}

class Square impl geo::Area, shapes::Sized, ToString {
    pub fn area(const self) -> i32 {
        return 4
    }

    pub fn size(const self) -> i32 {
        return 2
    }

    pub fn op as (const self) -> string {
        return "square"
    }
}

class Held impl Holder::Inner, Folded {
    pub fn inner(self) -> i32 {
        return 8
    }

    pub fn folded(const self) -> i32 {
        return 32
    }
}

fn <T impl geo::Area> area_of(v: T) -> i32 {
    return v.area()
}

fn <T impl shapes::Sized> size_of(v: T) -> i32 {
    return v.size()
}

fn <T impl Folded> folded_of(v: T) -> i32 {
    return v.folded()
}

fn <T impl Named> id_of(v: T) -> i32 {
    return v.id()
}

fn local() -> i32 {
    class Local impl Named {
        pub fn id(const self) -> i32 {
            return 16
        }
    }

    return id_of(Local())
}

fn main() -> i32 {
    var s    = Square()
    var held = Held()
    var text = s as string
    return area_of(s) + size_of(s) + held.inner() + local() + folded_of(held) + (text.size() as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 68
