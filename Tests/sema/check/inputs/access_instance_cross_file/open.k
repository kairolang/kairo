// The same shape reaching only a `pub` member.
import self::base::Base

class <T: type> Open {
    pub fn go(self, x: *T) -> i32 {
        return x->shown()
    }
}

class Host derives Base {
    pub fn Host(self) { }
}

fn main() -> i32 {
    var o = Open<Host>()
    var h = Host()
    return o.go(&h)
}
