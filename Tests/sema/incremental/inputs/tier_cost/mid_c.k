import base

pub fn mid_c(x: i32) -> i32 {
    var *p = @create base::Rec{a: x}
    var r  = base::scale(p->a)
    @destroy p
    return r + 3
}
