// An argument is fitted to its parameter's type wherever the list stands:
// above the class, in a specialization's pattern, and for the types a
// literal is converted to (`byte`, `char`, a float).

fn above() -> i32 {
    var a: Gain<3> = Gain<1.5 * 2.0>()
    return a.at() as i32                                           // 3
}

class Holder {
    pub var g: Gain<0.5>
    fn Holder(self) { self.g = Gain<0.5>() }
}

class <> Pick<3.0> {
    fn Pick(self) { }
    fn get(const self) -> i32 { return 5 }
}
class <eval F: f32> Pick {
    fn Pick(self) { }
    fn get(const self) -> i32 { return 1 }
}

class <eval F: f32> Gain {
    fn Gain(self) { }
    fn at(const self) -> f32 { return F }
}

class <eval B: byte> Raw {
    fn Raw(self) { }
    fn get(const self) -> i32 { return B as i32 }
}
class <eval A: [byte; 2]> Raws {
    fn Raws(self) { }
    fn get(const self) -> i32 { return A[1] as i32 }
}

class <eval C: char> Letter {
    fn Letter(self) { }
    fn get(const self) -> i32 { return C as i32 }
}

// a field's default names the struct's own parameter
struct <eval N: i32> Part {
    var x: i32 = N
    var y: i32 = 1
}
class <eval V: Part<3>> At {
    fn At(self) { }
    fn get(const self) -> i32 { return V.x }
}

fn <eval N: i64> least() -> i64 { return N }

fn main() -> i32 {
    var h = Holder()
    var a: Letter<'a'> = Letter<97>()
    var p: At<Part<3> { x: 3, y: 1 }> = At<Part<3> { y: 1 }>()
    var r = above() + Pick<3>().get() + Pick<2>().get()             // 3 + 5 + 1
    r += (h.g.at() * 4.0f32) as i32                                // 2
    r += Raw<4>().get() + Raws<[1, 6]>().get()                     // 4 + 6
    r += a.get() - 90                                              // 7
    r += p.get()                                                   // 3
    r += if Gain<-1.0e-40>().at() < 0.0f32 => 8 else => 0          // 8
    r += if least<i64::MIN>() == i64::MIN => 16 else => 0          // 16
    return r                                                       // 55
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -w %s -o %t.exe
// RUN: %t.exe; test $? -eq 55
