import self::ext
import self::far
import self::gen::hold
import self::p::P

pub fn use() -> i32 {
    return hold<P>() + far::far()
}
