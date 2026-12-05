// oracle for generic-pack-decl-def.k
template <class... T> int many(T...);
template <class... A> int many(A... xs) { return 0; }

template <class T, class... U> int head(T, U...);
template <class A, class... B> int head(A x, B... rest) { return 1; }

template <class T> struct Box {
    template <class... U> int count(U...);
};

template <class T> template <class... U> int Box<T>::count(U... xs) { return 2; }

int use_all(Box<int> *b) {
    return many(1, 2.5) + head(1, true) + b->count(1, 2);
}
