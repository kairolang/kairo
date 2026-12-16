// m.k: a panic under line directives (kcc_panic_site_line_mark.k).
@file("gen/m.in")
@line(60)
pub fn first(k: i32) panic(i32) -> i32 {
    if k < 0 { panic 1 }
    return k + 1
}
