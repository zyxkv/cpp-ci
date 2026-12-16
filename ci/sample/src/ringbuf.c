#include "ringbuf.h"

#include <string.h>

int ringbuf_init(ringbuf_t *rb, uint8_t *storage, size_t cap) {
    if (rb == NULL || storage == NULL || cap == 0) {
        return -1;
    }
    rb->data = storage;
    rb->cap = cap;
    rb->head = 0;
    rb->tail = 0;
    memset(storage, 0, cap);
    return 0;
}

size_t ringbuf_capacity(const ringbuf_t *rb) {
    return (rb == NULL) ? 0 : rb->cap;
}

size_t ringbuf_size(const ringbuf_t *rb) {
    if (rb == NULL) {
        return 0;
    }
    return rb->head >= rb->tail ? rb->head - rb->tail : rb->cap - rb->tail + rb->head;
}

int ringbuf_push(ringbuf_t *rb, uint8_t byte) {
    if (rb == NULL || rb->cap == 0) {
        return -1;
    }
    size_t next = (rb->head + 1) % rb->cap;
    if (next == rb->tail) {
        return -1; /* full */
    }
    rb->data[rb->head] = byte;
    rb->head = next;
    return 0;
}

int ringbuf_pop(ringbuf_t *rb, uint8_t *out) {
    if (rb == NULL || out == NULL || rb->cap == 0) {
        return -1;
    }
    if (rb->head == rb->tail) {
        return -1; /* empty */
    }
    *out = rb->data[rb->tail];
    rb->tail = (rb->tail + 1) % rb->cap;
    return 0;
}

void ringbuf_clear(ringbuf_t *rb) {
    if (rb == NULL) {
        return;
    }
    rb->head = 0;
    rb->tail = 0;
}
