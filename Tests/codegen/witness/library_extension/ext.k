import self::show::*

extend u8 impl Show {
    fn show(const self) -> i32 {
        return (self as i32) + 100
    }
}

extend u8 impl Conv<i64> {
    fn conv(const self) -> i64 {
        return (self as i64) + 1000
    }
}
