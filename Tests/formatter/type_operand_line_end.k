// RUN: %kfmt --stdout %s | diff -u %S/expected/type_operand_line_end.k -
// RUN: %kfmt --check %S/expected/type_operand_line_end.k
//
// A sizeof, alignof or typeof operand that ends a line inside parentheses
// ends at its type, not on the next line: copied as written it must not
// bring a blank line along, and formatting again must not add another.
priv eval fn <T> by_shift() -> bool {
    return __builtin_is_trivially_relocatable<T>()
           && (sizeof T <= 2 * sizeof usize
               || (__builtin_is_trivially_copyable<T>() && sizeof T <= SORT_REGISTER_BYTES))
}

priv eval fn <T> by_align() -> bool {
    return __builtin_is_trivially_relocatable<T>()
        && (alignof T
            || (__builtin_is_trivially_copyable<T>() && sizeof T <= SORT_REGISTER_BYTES_WIDE))
}

priv eval fn <T> by_paren() -> bool {
    return __builtin_is_trivially_relocatable<T>()
        && (sizeof(usize)
            || (__builtin_is_trivially_copyable<T>() && sizeof T <= SORT_REGISTER_BYTES_WIDE))
}

priv eval fn <T> by_type() -> bool {
    return __builtin_is_trivially_relocatable<T>()
        && (typeof T
            || (__builtin_is_trivially_copyable<T>() && sizeof T <= SORT_REGISTER_BYTES_WIDER))
}
