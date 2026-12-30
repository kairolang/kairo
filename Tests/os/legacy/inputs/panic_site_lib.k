// The panic whose place panic_site_host.cc asks for (no RUN line;
// panic_site_run.k).
pub fn half(n: i32) panic(i32) -> i32 {
    if n % 2 == 1 {
        panic n
    }

    return n / 2
}
