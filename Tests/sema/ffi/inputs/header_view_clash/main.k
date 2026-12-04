// a.h and b.h, each through its own file, cannot be parsed together.
import fa
import fb

fn main() -> i32 {
    return fa::ga() + fb::gb()
}
