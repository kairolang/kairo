pub class Far {
    pub var n: i32 = 0

    pub fn Far(self, n: i32) {
        self.n = n
    }

    pub fn repr(const self) -> string {
        return f"far{self.n}"
    }
}

// Not public: only the witness of the file's own `impl` reaches it.
pub class Kept impl Repr {
    pub var n: i32 = 0

    pub fn Kept(self, n: i32) {
        self.n = n
    }

    priv fn repr(const self) -> string {
        return f"kept{self.n}"
    }
}
