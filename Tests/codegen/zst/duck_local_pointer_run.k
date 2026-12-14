// In a `: type` body, a local initialised from the address of a member
// only the instance resolves is the instance's too: calls through it
// (`p->get()`) and through the member read in place (`self.dyn()->t.get()`)
// go with the instance, as they do without zero-sized fields involved.

struct Marker { }

struct Tab {
    var n: i32
}

extend Tab {
    fn get(self) -> i32 = self.n
    fn add(self, k: i32) -> i32 = self.n + k
}

struct Host {
    var m: Marker
    var t: Tab
}

class <T: type> Front {
    var host: *T

    fn dyn(self) -> *T = self.host

    fn via_local(self) -> i32 {
        var *p = &self.dyn()->t
        return p->add(p->get())
    }

    fn in_place(self) -> i32 = self.dyn()->t.get()

    fn marker_at(self) -> unsafe *u8 = (unsafe &self.dyn()->m) as unsafe *u8
}

fn main() -> i32 {
    var h = Host { t: Tab { n: 21 } }
    var f = Front<Host> { host: &h }
    if f.via_local() != 42 {
        return 1
    }

    if f.in_place() != 21 {
        return 2
    }

    if (f.marker_at() as usize) - (&h as usize) != (offsetof Host.m) {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
