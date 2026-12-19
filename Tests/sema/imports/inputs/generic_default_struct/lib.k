pub struct Two {
    pub var a: u8
    pub var b: u8
}

pub struct Wide {
    pub var x: u64
    pub var y: u32
}

pub class <T = Two> Meter {
    pub fn Meter(self) { }

    pub fn size(const self) -> usize {
        return sizeof T
    }

    pub fn align(const self) -> usize {
        return alignof T
    }
}

pub class <T> Boxed {
    pub var tag: u8

    pub fn Boxed(self, tag: u8) {
        self.tag = tag
    }

    pub fn size(const self) -> usize {
        return sizeof T
    }
}
