// Imported by main.k: checked and lowered before its callers are checked.
var last: string = ""

pub fn mk() -> string {
    var n = 1
    return f" text {n} "
}

pub fn make_vec() -> [i32] {
    return [1, 2, 3]
}

pub fn remember(s: string) {
    last = s
}

pub class Kept {
    pub var s: string

    pub fn Kept(self, s: string) {
        self.s = s
    }

    pub fn set(self, s: string) {
        self.s = s
    }
}

pub class Span {
    pub var s: [i32;]

    pub fn Span(self, s: [i32;]) {
        self.s = s
    }
}

pub class Copies {
    pub var s: string

    pub fn Copies(self, s: string) {
        self.s = s.copy()
    }
}

pub class Reads {
    pub var n: usize

    pub fn Reads(self, s: string) {
        self.n = s.size()
    }
}
