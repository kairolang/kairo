// An object a static keeps is accepted when its destructor may take it back
// out: through a function it calls, or through a pointer to the holder.

struct Holder {
    var at: *Linked? = &null
}

static keep:   *Named? = &null
static holder: Holder  = Holder {}

fn forget() {
    keep = &null
}

class Named {
    var n: i32 = 4

    fn Named(self) { }

    @move fn Named(self, other: Self) = default

    fn reg(self) {
        keep = &self
    }

    fn op finally(self) {
        forget()
    }
}

class Linked {
    var n:  i32      = 5
    var by: *Holder? = &null

    fn Linked(self, by: *Holder) {
        self.by = by
    }

    @move fn Linked(self, other: Self) {
        self.n   = other.n
        self.by  = other.by
        other.by = &null
    }

    fn reg(self) {
        holder.at = &self
    }

    fn op finally(self) {
        var *h? = self.by
        if h != &null {
            h->at = &null
        }
    }
}

fn named() -> i32 {
    var a = Named()
    a.reg()
    return 4
}

fn linked() -> i32 {
    var b = Linked(&holder)
    b.reg()
    return 5
}

fn main() -> i32 {
    var r = named() + linked()
    return if (keep == &null && holder.at == &null) => (r) else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 9
