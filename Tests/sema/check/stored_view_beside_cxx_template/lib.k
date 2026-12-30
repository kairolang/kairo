// Imported by main.k: checked and lowered before its callers are checked
ffi "c++" import "vector"

var last: string = ""

var lengths: cxx::std::vector<usize>

pub fn mk() -> string {
    var n = 1
    return f" text {n} "
}

pub fn remember(s: string) {
    lengths.push_back(s.size())
    last = s
}

pub fn remember_through(s: string) {
    remember(s)
}

pub class Kept {
    pub var s: string

    pub fn Kept(self, s: string) {
        lengths.push_back(s.size())
        self.s = s
    }

    pub fn set(self, s: string) {
        lengths.push_back(s.size())
        self.s = s
    }
}

pub fn counted(s: string) -> usize {
    lengths.push_back(s.size())
    return lengths.size()
}
