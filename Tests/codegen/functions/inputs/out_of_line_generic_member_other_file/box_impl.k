import box::*
import twice::*

fn bias() -> i32 {
    return 1
}

fn <T> Box<T>::get(const self) -> T {
    var x: T = self.v
    return x
}

fn <T> Box<T>::k(const self) -> i32 {
    return twice(3) + bias()
}

fn <T> Box<T>::size(const self) -> usize = sizeof T
