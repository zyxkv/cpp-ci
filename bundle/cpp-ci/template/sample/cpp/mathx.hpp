#ifndef SAMPLE_MATHX_HPP
#define SAMPLE_MATHX_HPP

#include <cstddef>
#include <cstdint>
#include <stdexcept>
#include <vector>

#include "ringbuf.h"

namespace sample {

/* 对 C 环形队列的 RAII 封装（演示 C/C++ 混合项目）。 */
class RingBuffer {
  public:
    explicit RingBuffer(std::size_t cap) : storage_(cap) {
        if (ringbuf_init(&rb_, storage_.data(), storage_.size()) != 0) {
            throw std::invalid_argument("RingBuffer: invalid capacity");
        }
    }
    RingBuffer(const RingBuffer &) = delete;
    RingBuffer &operator=(const RingBuffer &) = delete;
    ~RingBuffer() = default;

    bool push(std::uint8_t v) {
        return ringbuf_push(&rb_, v) == 0;
    }
    bool pop(std::uint8_t &out) {
        return ringbuf_pop(&rb_, &out) == 0;
    }
    std::size_t size() const {
        return ringbuf_size(&rb_);
    }
    std::size_t capacity() const {
        return ringbuf_capacity(&rb_);
    }
    void clear() {
        ringbuf_clear(&rb_);
    }

  private:
    std::vector<std::uint8_t> storage_;
    ringbuf_t rb_{};
};

struct Stats {
    double mean;
    double variance;
};

/* 对字节序列做统计（演示 C++ 算法 + C 数据）。 */
Stats summarize(const std::vector<std::uint8_t> &data);

} // namespace sample

#endif
