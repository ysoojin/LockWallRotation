#ifndef LWR_ROTATION_H
#define LWR_ROTATION_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// SIZE_MAX means no currently selected item (or no available items).
size_t lwr_next(size_t count, size_t current, int random_order, uint32_t random_value);
#ifdef __cplusplus
}
#endif
#endif
