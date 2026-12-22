// Neither file that instantiates the mixin spells 'hidden' or 'secret_'.
import self::base::Base
import self::mix::Mix

class Host derives Base, Mix<Host> {
    pub fn Host(self) { }
}

fn main() -> i32 {
    var h = Host()
    return h.go()
}
