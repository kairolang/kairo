// RUN: { %kairo --error-format=basic --type-check-only %s 2>&1 || true; } | %FileCheck %s
//
// In a bounded mixin the extension lookup on a value typed through
// `self.dyn()` is the lookup on the written type: an extension of another
// class and a name nothing declares are both unresolved members.

class Point {
    pub var x: i32 = 0

    fn Point(self, x: i32) {
        self.x = x
    }
}

class Other {
    pub var y: i32 = 0

    fn Other(self) = default
}

extend Other {
    pub fn only_other(const self) -> i32 {
        return self.y
    }
}

interface Getter {
    fn get(const self) -> Point
}

class <X derives Mix<X> impl Getter> Mix {
    fn dyn(self) -> *X {
        return &self as *X
    }

    pub fn local(self) -> i32 {
        var b = self.dyn()->get()
        return b.only_other()
    }

    pub fn missing(self) -> i32 {
        return self.dyn()->get().nowhere()
    }
}

class N derives Mix<N> impl Getter {
    fn get(const self) -> Point {
        return Point(7)
    }
}

fn main() -> i32 {
    return 0
}

// CHECK: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R025E]: no member named 'only_other' in 'Point'
// CHECK: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R025E]: no member named 'nowhere' in 'Point'
