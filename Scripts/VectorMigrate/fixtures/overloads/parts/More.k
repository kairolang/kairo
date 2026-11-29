ffi "c++" import "vector"

import parts::Reg::Reg

extend Reg {
    pub fn add_all(self, const xs: [u32]) {
        for var i: usize = 0; i < xs.size(); ++i {
            self.ids.push_back(xs[i])
        }
    }
}
