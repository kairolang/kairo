// A body in the file that declares the member may name it through a
// `: type` parameter: `priv` is the file's. Both forms of
// access_generic_receiver.k, with the member and the body in one file, build
// and run.

pub class <T: type> Mix {
    pub fn dyn(self) -> unsafe *T { return unsafe ((&self) as *T) }

    pub fn peek(self) -> i32 {
        return self.dyn()->f_ + self.dyn()->hid()
    }
}

pub class Fin derives Mix<Fin> {
    priv var f_: i32 = 3
    priv fn hid(self) -> i32 { return 4 }
}

fn <T: type> peek_t(x: *T) -> i32 { return x->f_ + x->hid() }

fn main() -> i32 {
    var f = Fin()
    return if (f.peek() + peek_t<Fin>(&f) == 14) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d
// RUN: %t.exe
