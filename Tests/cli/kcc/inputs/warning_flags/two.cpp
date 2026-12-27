int main() {
    shelf::Shelf<int> s{0};
    return s.get(1) + shelf::first(0, 4) + calls_old::again(0);
}
