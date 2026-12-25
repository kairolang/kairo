// The entry of args_loader.c (args_x86_64.k, no RUN line).
ffi "c" {
    fn args_loader() -> i32
}

fn main() -> i32 {
    return unsafe args_loader()
}
