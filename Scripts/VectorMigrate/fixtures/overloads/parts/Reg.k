ffi "c++" import "vector"

pub class Reg {
    pub var ids: cxx::std::vector<u32>

    pub fn Reg(self) = default

    pub fn add_all(self, const xs: cxx::std::vector<u32>) {
        for var i: usize = 0; i < xs.size(); ++i {
            self.ids.push_back(xs[i])
        }
    }
}
