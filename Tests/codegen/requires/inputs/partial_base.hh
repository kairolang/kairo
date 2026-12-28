namespace part {

struct Root { };

template <class T> struct Pointer { };
template <class T> struct Pointer<T *> : Root { };

template <class... Ts> struct Mix : Ts... { };

} // namespace part
