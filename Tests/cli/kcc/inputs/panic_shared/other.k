// other.k: a second Kairo shared library with panic sites, which
// kcc_panic_shared_lib.k's host loads and unloads at run time.
pub struct Boom { var n: i32 }

pub fn go(k: i32) panic(Boom) {
    if k < 0 { panic Boom { n: k } }
}
