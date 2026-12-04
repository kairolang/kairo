#pragma once

// Takes its argument by value.
template <class T> int take_by_value(T t) {
    (void)t;
    return 1;
}
