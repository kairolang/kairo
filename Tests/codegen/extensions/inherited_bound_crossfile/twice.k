// Corpus for main.k: an extension of box.k's class that states no bound
// and calls through the one the class puts on its parameter.

import self::box::*

extend <K> Box<K> {
    pub fn twice(self) -> i32 = self.v.loud() * 2
}
