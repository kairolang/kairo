// Corpus for sema/check/access_generic_receiver.k: a mixin whose body reaches
// the class that derives it through `self.dyn()`.
pub class <T: type> Mix {
    pub fn dyn(self) -> unsafe *T { return unsafe ((&self) as *T) }

    pub fn peek(self) -> i32 {
        return self.dyn()->f_
    }

    pub fn call_hid(self) -> i32 {
        return self.dyn()->hid()
    }

    pub fn ok(self) -> i32 {
        return self.dyn()->g_ + self.dyn()->vis()
    }
}
