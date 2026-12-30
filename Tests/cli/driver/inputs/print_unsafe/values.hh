struct Sum {
    int v;
    Sum operator+(const Sum &o) const;
    int operator[](int i) const;
};

struct Fun {
    int operator()(int x) const;
};

Fun make();
int plain(int x);
Sum make_sum();
