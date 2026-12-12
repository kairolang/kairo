pub struct Name {
    pub var bytes: [const u8;]
}

extend Name {
    pub fn to_string(const self) -> string? {
        return string::from_utf8(self.bytes)
    }
}

pub fn pick(i: usize) -> Name? {
    if i > 0 {
        return null
    }

    return Name { bytes: b"a" }
}

pub struct Family {
    pub var v: i32 = 4
}

pub class Addr {
    pub var v: i32

    pub fn Addr(self, v: i32) {
        self.v = v
    }

    pub fn family(self) -> Family? {
        if self.v == 0 {
            return null
        }

        return Family { v: self.v }
    }
}
