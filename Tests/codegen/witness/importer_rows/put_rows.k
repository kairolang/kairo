// Imported by cxx_template_generic_member.k; it sees none of the extensions.

ffi "c++" import "wrap.h"

pub interface Show {
    fn show(const self) -> i32
}

pub interface Put {
    fn <V impl Show> put(const self, v: V, k: i32) -> i32
    fn <A impl Show, B impl Show> both(const self, k: i32, const a: A, b: B) -> i32
}

pub fn <U impl Put, W impl Show> inferred(const w: Wrap<U>, const x: W) -> i32 {
    return w.get().put(x, 2)
}

pub fn <U impl Put, W impl Show> two(const w: Wrap<U>, x: W) -> i32 {
    return w.get().both(1, x, 7)
}
