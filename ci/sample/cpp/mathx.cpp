#include "mathx.hpp"

#include <cmath>
#include <stdexcept>

namespace sample {

Stats summarize(const std::vector<std::uint8_t> &data) {
    if (data.empty()) {
        throw std::invalid_argument("summarize: empty input");
    }
    double sum = 0.0;
    for (std::uint8_t v : data) {
        sum += static_cast<double>(v);
    }
    const double mean = sum / static_cast<double>(data.size());
    double acc = 0.0;
    for (std::uint8_t v : data) {
        const double d = static_cast<double>(v) - mean;
        acc += d * d;
    }
    return Stats{mean, acc / static_cast<double>(data.size())};
}

} // namespace sample
