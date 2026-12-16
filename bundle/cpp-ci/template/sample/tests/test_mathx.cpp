#include "mathx.hpp"

#include <cassert>
#include <cmath>
#include <cstdio>
#include <stdexcept>
#include <vector>

namespace {

int run_tests() {
    using sample::RingBuffer;
    using sample::Stats;
    using sample::summarize;

    RingBuffer rb(8);
    assert(rb.capacity() == 8);
    for (std::uint8_t i = 0; i < 7; ++i) {
        assert(rb.push(i));
    }
    assert(!rb.push(42)); // full
    std::uint8_t v = 0;
    for (std::uint8_t i = 0; i < 7; ++i) {
        assert(rb.pop(v));
        assert(v == i);
    }
    assert(!rb.pop(v));

    bool threw = false;
    try {
        RingBuffer bad(0);
    } catch (const std::invalid_argument &) {
        threw = true;
    }
    assert(threw);

    std::vector<std::uint8_t> data{1, 2, 3, 4};
    Stats s = summarize(data);
    assert(std::fabs(s.mean - 2.5) < 1e-12);
    assert(std::fabs(s.variance - 1.25) < 1e-12);

    std::printf("PASS test_mathx\n");
    return 0;
}

} // namespace

int main() {
    try {
        return run_tests();
    } catch (const std::exception &e) {
        std::fprintf(stderr, "FAIL test_mathx: %s\n", e.what());
        return 1;
    }
}
