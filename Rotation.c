#include "Rotation.h"
size_t lwr_next(size_t count, size_t current, int random_order, uint32_t random_value) {
    if (!count) return SIZE_MAX;
    if (count == 1) return 0;
    if (current >= count) return random_order ? random_value % count : 0;
    if (!random_order) return (current + 1) % count;
    size_t offset = random_value % (count - 1);
    return offset >= current ? offset + 1 : offset;
}
