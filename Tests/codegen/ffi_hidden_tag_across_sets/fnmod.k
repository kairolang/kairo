// Imported by main.k; not a test of its own (lit.local.cfg). The guard
// gives this module's headers a clang parse of their own, after main.k's.
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(_WIN32) {
    ffi "c++" import "fn.h" as f

    pub type Hid = f::hid_t

    pub fn read(p: unsafe *Hid) unsafe -> i32 {
        return f::hid(p)
    }
}
