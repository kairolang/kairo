#include "secant.k"
#include <cstdio>

struct Complex {
    double re, im = 0;
    constexpr Complex operator+(const Complex &o) const { return {re + o.re, im + o.im}; }
    constexpr Complex operator-(const Complex &o) const { return {re - o.re, im - o.im}; }
    constexpr Complex operator*(const Complex &o) const { return {re * o.re - im * o.im, re * o.im + im * o.re}; }
    constexpr Complex operator/(const Complex &o) const {
        double n = o.re * o.re + o.im * o.im;
        return {(re * o.re + im * o.im) / n, (im * o.re - re * o.im) / n};
    }
    constexpr bool operator==(const Complex &) const = default;
};

struct Imaginary final : secant::Secant<Complex> {
    constexpr Complex f(Complex z) const noexcept override { return z * z + Complex{1}; }
};

struct CubeRoot final : secant::Secant<double> {
    constexpr double f(double x) const noexcept override { return x * x * x - 2; }
};

template <class T>
constexpr T root(const Equation<T> &e, T a, T b) { return e.solve(a, b); }

static_assert(root<Complex>(Imaginary{}, {1, 1}, {0.5, 0.5}) == Complex{0, 1});
static_assert(root(CubeRoot{}, 1.0, 2.0) > 1.2599);
static_assert(root(CubeRoot{}, 1.0, 2.0) < 1.2600);

int main() {
    const Imaginary i;
    const CubeRoot  c;
    const Complex   z = root<Complex>(i, {1, 1}, {0.5, 0.5});
    std::printf("%g %+gi\n%.6f\n", z.re, z.im, root(c, 1.0, 2.0));
}
