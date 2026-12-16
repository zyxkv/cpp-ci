#ifndef RINGBUF_H
#define RINGBUF_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 定长字节环形队列（单线程使用；线程安全版本请自行加锁或用 SPSC 变体）。 */
typedef struct {
    uint8_t *data;
    size_t cap;
    size_t head;
    size_t tail;
} ringbuf_t;

/* 成功返回 0；参数非法返回 -1。 */
int ringbuf_init(ringbuf_t *rb, uint8_t *storage, size_t cap);
size_t ringbuf_size(const ringbuf_t *rb);
size_t ringbuf_capacity(const ringbuf_t *rb);
int ringbuf_push(ringbuf_t *rb, uint8_t byte);
int ringbuf_pop(ringbuf_t *rb, uint8_t *out);
void ringbuf_clear(ringbuf_t *rb);

#ifdef __cplusplus
}
#endif

#endif
