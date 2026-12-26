// Compiled on its own by main.k: allocates nothing.

ffi "c" {
    pub fn add(a: i32, b: i32) -> i32 {
        return a + b
    }
}
