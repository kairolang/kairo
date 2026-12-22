// Corpus for sema/check/access_instance_cross_file.k: a mixin reaching the
// class that derives it, and so that class's base, through `self.dyn()`.
pub class <T: type> Mix {
    pub fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    pub fn go(self) -> i32 {
        return self.dyn()->hidden() + self.dyn()->secret_
    }
}
