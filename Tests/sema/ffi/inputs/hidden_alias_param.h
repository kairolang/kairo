#pragma once

// parameters written through aliases only the class may name
template <class K, class V> class KeyMap {
    template <class T> struct const_ref { using type = const T &; };
    template <class T> using key_arg_t = typename const_ref<T>::type;
    using key_t = K;

    K k{};
    V v{};

protected:
    using key_ptr_t = K *;

public:
    using open_key_t = K;

    void put(K a, V b) { k = a; v = b; }
    bool by_template_alias(key_arg_t<K> a) const { return a == k; }
    bool by_alias(key_t a) const { return a == k; }
    bool by_alias_ref(const key_t &a) const { return a == k; }
    bool by_open_alias(open_key_t a) const { return a == k; }
    bool by_pointer_alias(key_ptr_t a) const { return *a == k; }
};
