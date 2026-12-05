// entry.k: the build's entry module; a/m.k and b/m.k are its imports, so
// --emit-headers writes a header for each.
import self::a::m as ma
import self::b::m as mb
pub fn both(k: i32) -> i32 { return (try ma::first(k) catch => 0) + (try mb::after(k) catch => 0) }
