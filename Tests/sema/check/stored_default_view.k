// A default that is a view of a temporary it makes lives to the end of the
// statement that leaves the argument out. A call that leaves it out and keeps
// the value is an error at the call, as the same value written as the argument
// is. So is what takes it with no call written: a constructor that leaves out a
// base or a field, and a construction or a variable of a type with no
// constructor, with a note at the base or field that takes it. A passed
// argument, a default that owns its bytes, a literal, a function that only
// reads and an object that ends with its statement are fine, and so is a class
// that is only ever built with the field given and a variable that is never read.

fn mk() -> string {
    var n = 1
    return f" text {n} "
}

fn make_vec() -> [i32] {
    return [1, 2, 3]
}

class Kept {
    pub var s: string

    fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }

    fn set(self, s: string = mk()[1..3]) {
        self.s = s
    }
}

fn push(@inout out: [[i32;]], s: [i32;] = make_vec()) {
    out.push(s)
}

class Der derives Kept {
    fn Der(self) {
        Kept::Kept(self)
    }
}

class Left derives Kept {
    pub var n: i32

    fn Left(self) {
        self.n = 1
    }
}

class Bare derives Kept { }

class Holds {
    pub var k: Kept

    fn Holds(self) { }
}

class Owns {
    pub var k: Kept
}

class Init {
    pub var k: Kept = Kept()

    fn Init(self) { }
}

fn <T> wrap(x: T) -> Kept {
    return Kept()
}

class <T> Wrap {
    pub var s: string

    fn Wrap(self, s: string = mk().trim()) {
        self.s = s
    }
}

fn give() -> Kept {
    return Kept()
}

class Passes derives Kept {
    fn Passes(self) {
        Kept::Kept(self, "p")
    }
}

class Sets {
    pub var k: Kept

    fn Sets(self) {
        self.k = Kept("a")
    }
}

class Later {
    pub var k: Kept

    fn Later(self) {
        self.reset()
    }

    fn reset(self) {
        self.k = Kept("b")
    }
}

class Fine {
    pub var s: string
    pub var n: usize

    fn Fine(self, s: string = mk().trim().copy(), t: string = "t", u: string = mk().trim()) {
        self.s = s
        self.n = t.size() + u.size()
    }
}

fn read(s: string = mk().trim()) -> usize {
    return s.size()
}

fn main() -> i32 {
    var k = Kept()
    var p = Kept("p")
    p.set()
    var v: [[i32;]] = []
    push(&v)
    var w = Wrap<i32>()
    var f = Fine()
    var n = Kept().s.size() + read() + f.n + k.s.size() + p.s.size() + v.size()
    return n as i32
}

class Plain {
    pub var k: Kept
}

struct Rec {
    pub var k: Kept
}

class Outer {
    pub var h: Plain
}

class Skips {
    pub var h: Plain
    pub var n: i32

    fn Skips(self) {
        self.n = 1
    }
}

class <T> Box {
    pub var v: T
}

class Statics {
    pub static sh: Plain
}

var global: Plain

fn unnamed() {
    var a: Plain
    var b = Plain()
    var c = Plain {}
    var d = Rec {}
    var e = Rec()
    var f: [Plain; 2]
    var *g = @create Plain()
    var h = Bare()
    var i = Outer()
    var j = Box<Kept>()
    var m: [Kept; 2]
    var o = Owns {}
}

fn given() {
    var a = Plain { k: Kept("x") }
    var b = Rec { k: Kept("y") }
    var c: [Plain; 2] = [Plain { k: Kept("x") }, Plain { k: Kept("y") }]
    var *d = @create Plain { k: Kept("w") }
    var e = Box<i32>()
    var f = Owns { k: Kept("z") }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: stored_default_view.k:38:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:45:8: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:42:20: note [{{.*}}]: base 'Kept' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:55:8: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:53:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:63:23: error [SC484E]: a 'Kept' that borrows a temporary initializes field 'k', but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:69:12: error [SC484E]: a 'Kept' that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:81:12: error [SC484E]: a 'Kept' that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:125:13: error [SC484E]: a 'Kept' that borrows a temporary initializes 'k', but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:127:5: error [SC484E]: a string view that borrows a temporary is stored by 'set' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:27:30: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:129:5: error [SC484E]: a slice that borrows a temporary is stored by 'push' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:32:43: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:130:13: error [SC484E]: a 'Wrap{{.*}}' that borrows a temporary initializes 'w', but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:75:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:152:8: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:162:16: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:165:5: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:169:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:170:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:171:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:141:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:172:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:141:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:173:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:174:22: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:175:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:50:20: note [{{.*}}]: base 'Kept' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:176:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:137:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:177:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:158:9: note [{{.*}}]: field 'v' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: stored_default_view.k:178:9: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:179:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: stored_default_view.k:23:31: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: stored_default_view.k:59:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
