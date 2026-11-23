ffi "c++" import "vector"

pub class Store {
    pub var ids:   cxx::std::vector<u32>
    pub var names: cxx::std::vector<u32>

    pub fn Store(self) = default

    pub fn add(self, x: u32) {
        self.ids.push_back(x)
        self.names.push_back(x)
    }
}
