// An override returns what its base returns: a pointer to an atomic is another
// type than a pointer to a plain value, and neither stands for the other.

class Base {
    var kept: atomic i64 = 0
    var bare: i64        = 0

    virtual fn shared(self) -> *atomic i64 {
        return &self.kept
    }

    virtual fn plain(self) -> *i64 {
        return &self.bare
    }
}

class Same derives Base {
    override fn shared(self) -> *atomic i64 {
        return &self.kept
    }
}

class Drops derives Base {
    override fn shared(self) -> *i64 {
        return &self.bare
    }
}

class Adds derives Base {
    override fn plain(self) -> *atomic i64 {
        return &self.kept
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: override_result.k:24:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: override_result.k:30:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
