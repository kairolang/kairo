/* Prints the bits: printf itself is the C library's hard-float code. */
#include <math.h>
#include <stdio.h>
volatile double two = 2.0, three = 3.0;
volatile float half_f = 0.5f;
double quotient(double a, double b) { return a / b; }
int compare(double a, double b) {
    return isless(a, b) + 2 * isgreater(a, b) + 4 * isnan(a) + 8 * !!isfinite(a) + 16 * !!isless(half_f, 1.0f);
}
int main(void) {
    union { double d; unsigned long long u; } v;
    v.d = quotient(two, three) + half_f;
    printf("c %llx %d %d\n", v.u, compare(two, three), (int)sizeof(double_t));
    return 0;
}
