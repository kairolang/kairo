struct Counter {
    int n;
    Counter(int k) : n(k) {}
    int get() const { return n; }
};

inline int tick(int x) { return x + 1; }
