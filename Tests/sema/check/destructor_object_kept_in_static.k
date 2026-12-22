// An object kept in a static by one of its methods dangles there once its
// block ends. A destructor that cannot take it back out changes nothing: one
// that is empty, or that only writes the object itself or counts.

static keep: *Empty? = &null
static open: *File?  = &null
static live: i32     = 0

class Empty {
    var n: i32 = 0

    fn Empty(self) { }

    @move fn Empty(self, other: Self) = default

    fn reg(self) {
        keep = &self
    }

    fn op finally(self) { }
}

class File {
    var fd: i32 = 3

    fn File(self) { }

    @move fn File(self, other: Self) = default

    fn reg(self) {
        open = &self
    }

    fn close(self) {
        self.fd = -1
    }

    fn op finally(self) {
        self.close()
        live -= 1
    }
}

fn empty_destructor() {
    var a = Empty()
    a.reg()
}

fn own_destructor() {
    var b = File()
    b.reg()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: destructor_object_kept_in_static.k:46:5: error [SC484E]: a reference that borrows 'a' is stored by 'reg' past the call, but 'a' is destroyed at the end of its block
// CHECK: destructor_object_kept_in_static.k:51:5: error [SC484E]: a reference that borrows 'b' is stored by 'reg' past the call, but 'b' is destroyed at the end of its block
