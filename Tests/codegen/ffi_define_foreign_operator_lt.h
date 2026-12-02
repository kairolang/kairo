struct Key {
    int v;
    bool operator<(const Key& o) const;
};
inline int from_cxx(const Key& a, const Key& b) { return (a < b) ? 10 : 20; }
