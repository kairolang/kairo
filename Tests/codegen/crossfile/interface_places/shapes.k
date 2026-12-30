// The interface app.k imports: one declared at module scope in another file.

pub interface Sized {
    fn size(const self) -> i32
}
