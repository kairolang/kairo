pub class <T> Box {
    pub var v: T

    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn text(self) -> string {
        return f"{self.v}"
    }

    pub fn quoted(self) -> string {
        return f"<{self.v}>"
    }
}

pub class Plain {
    pub var a: i32 = 1
}

pub fn one() -> Box<Plain> {
    return Box<Plain>(Plain())
}

pub fn many() -> [Plain] {
    return [Plain()]
}
