// An `eval` binding takes the value of a generic eval(maybe) function that calls
// a method of its bound: a class's own, and one an extension of a generic type
// declares

pub interface Named {
    eval(maybe) fn weight(const self) -> i32
}

pub eval(maybe) fn <T impl Named> weigh(const a: T) -> i32 = a.weight()

pub class Own {
    pub var n: i32
    pub eval(maybe) fn Own(self, n: i32) {
        self.n = n
    }

    pub eval(maybe) fn weight(const self) -> i32 = self.n
}

pub struct <T> Box {
    pub var v: T
}

extend <T> Box<T> impl Named {
    pub eval(maybe) fn weight(const self) -> i32 = 5
}

eval OWN: i32 = weigh(Own(4))
eval BOX: i32 = weigh(Box<i32> { v: 1 })
eval assert OWN + BOX == 9

fn main() -> i32 {
    var n = 2
    return OWN + BOX + weigh(Own(n)) - 11
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
