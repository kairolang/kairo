// Imported by main.k: checked and lowered before its caller is checked.
pub fn mk() -> string {
    var n = 1
    return f" text {n} "
}

pub class Kept {
    pub var s: string

    pub fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }
}

pub class Holder {
    pub var k: Kept
}
