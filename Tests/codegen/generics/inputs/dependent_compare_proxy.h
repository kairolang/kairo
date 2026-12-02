// A C++ type whose operator== is no bool: the result is a record that only
// the instance knows of.
struct Diff {
    int d;
};

struct Pos {
    int v;
    Diff operator==(const Pos& o) const { return Diff{v - o.v}; }
};
