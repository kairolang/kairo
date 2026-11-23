pub interface Shape {
    fn area(self) -> i32
    eval if true {
        fn sides(self) -> i32
    } else {
        fn corners(self) -> i32
    }
}
