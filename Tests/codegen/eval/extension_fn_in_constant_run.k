// A constant may call an `eval fn` of an `extend` block, an operator included,
// wherever the block stands: a file-scope binding, an eval field and an eval
// local of another eval fn.
eval EARLY = Ext { x: 5 }.twice()

eval fn local() -> i32 {
    eval K = Ext { x: 3 }.twice()
    return K
}

struct Holder {
    eval H: i32 = Ext { x: 4 }.twice()
}

struct Ext {
    var x: i32 = 0
}

extend Ext {
    pub eval fn twice(const self) -> i32 = self.x * 2
    pub eval fn op == (const self, const o: Ext) -> bool = self.x == o.x
    pub fn runtime(const self) -> i32 = self.x + 1
}

struct <T> Wrap {
    var x: T
}

extend <T> Wrap<T> {
    pub eval fn get(const self) -> T = self.x
}

eval SAME = Ext { x: 1 } == Ext { x: 1 }
eval GOT  = Wrap<i32> { x: 7 }.get()

fn main() -> i32 {
    eval assert EARLY == 10 && local() == 6 && Holder::H == 8 && SAME && GOT == 7
    var e = Ext { x: GOT }
    return if e.runtime() == 8 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
