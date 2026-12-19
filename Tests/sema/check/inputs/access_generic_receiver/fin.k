// Corpus for sema/check/access_generic_receiver.k: the deriving class, in
// another file than its mixin.
import self::mix::{Mix}

pub class Fin derives Mix<Fin> {
    priv var f_: i32 = 3
    pub var g_: i32 = 4
    priv fn hid(self) -> i32 { return 1 }
    pub fn vis(self) -> i32 { return 2 }
}
