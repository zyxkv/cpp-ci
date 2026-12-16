#include "ringbuf.h"

#include <assert.h>
#include <stdint.h>
#include <stdio.h>

int main(void) {
    uint8_t storage[8];
    ringbuf_t rb;
    assert(ringbuf_init(&rb, storage, sizeof(storage)) == 0);
    assert(ringbuf_size(&rb) == 0);

    for (int i = 0; i < 7; ++i) {
        assert(ringbuf_push(&rb, (uint8_t)i) == 0);
    }
    assert(ringbuf_size(&rb) == 7);
    assert(ringbuf_push(&rb, 99) == -1); /* full */

    uint8_t v = 0;
    for (int i = 0; i < 7; ++i) {
        assert(ringbuf_pop(&rb, &v) == 0);
        assert(v == (uint8_t)i);
    }
    assert(ringbuf_pop(&rb, &v) == -1); /* empty */

    /* 回绕：填满再清空多次 */
    for (int round = 0; round < 5; ++round) {
        for (int i = 0; i < 7; ++i) {
            assert(ringbuf_push(&rb, (uint8_t)((round * 7) + i)) == 0);
        }
        for (int i = 0; i < 7; ++i) {
            assert(ringbuf_pop(&rb, &v) == 0);
        }
    }
    assert(ringbuf_push(&rb, 1) == 0);
    ringbuf_clear(&rb);
    assert(ringbuf_size(&rb) == 0);

    assert(ringbuf_init(&rb, storage, 0) == -1);
    assert(ringbuf_push(NULL, 1) == -1);

    printf("PASS test_ringbuf\n");
    return 0;
}
