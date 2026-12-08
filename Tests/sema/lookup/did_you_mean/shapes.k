pub class Vault {
    priv var secret: i32
    pub fn Vault(self, s: i32) { self.secret = s }
}

fn hidden() -> i32 { return 1 }

pub fn visible() -> i32 { return 2 }
