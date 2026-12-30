// A Kairo file with no crash handler, for the C++ host dash_l_plain.cc: its
// header and the file itself give the host the generic's check.
pub fn <T> at(x: T, i: usize) -> T {
    var a: [T; 4] = [x, x, x, x]
    return a[i]
}
