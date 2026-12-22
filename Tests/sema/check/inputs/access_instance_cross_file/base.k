// Corpus for sema/check/access_instance_cross_file.k: a base in one file,
// its private members named by a mixin in another.
pub class Base {
    priv fn hidden(const self) -> i32 = 7
    priv var secret_: i32 = 5
    pub fn shown(const self) -> i32 = 1
    pub fn Base(self) { }
}
