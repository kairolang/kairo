// Imported by main.k: value arguments holding strings, spelled in this file
// and matched against the ones spelled there.
pub struct Config {
    pub var size: i32
    pub var label: string
    eval fn Config(self, size: i32, label: string) {
        self.size = size
        self.label = label
    }
}

pub struct Pair {
    pub var two: [string; 2]
    eval fn Pair(self, a: string, b: string) {
        self.two = [a, b]
    }
}

pub class <eval P: Pair> Tag {
    pub fn Tag(self) { }
    pub fn total(const self) -> usize { return P.two[0].size() * (10 as usize) + P.two[1].size() }
}

pub fn total_pair(t: Tag<Pair("ab", "cde")>) -> usize {
    return t.total()
}

pub class <eval C: Config> Widget {
    pub fn Widget(self) { }
    pub fn total(const self) -> usize { return C.label.size() + (C.size as usize) }
}

pub fn total_small(w: Widget<Config(1, "small")>) -> usize {
    return w.total()
}

pub fn total_empty(w: Widget<Config(2, "")>) -> usize {
    return w.total()
}

pub fn total_long(w: Widget<Config(3, "abcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghij")>) -> usize {
    return w.total()
}
