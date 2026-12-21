#ifndef LWR_SCHEDULE_H
#define LWR_SCHEDULE_H
#include <stddef.h>
#define LWR_DAY_MINUTES 1440
#define LWR_DEFAULT_SCHEDULE "08:00,20:00"
// Strict HH:mm comma list, sorted and deduplicated. -1 means invalid.
static inline int lwr_parse_schedule(const char *s, int out[LWR_DAY_MINUTES]) {
    if (!s || !*s) return -1;
    unsigned char seen[LWR_DAY_MINUTES] = {0};
    for (;;) {
        if (*s < '0' || *s > '9') return -1;
        int h = *s++ - '0';
        if (*s < '0' || *s > '9') return -1;
        h = h*10 + *s++ - '0';
        if (*s++ != ':') return -1;
        if (*s < '0' || *s > '9') return -1;
        int m = *s++ - '0';
        if (*s < '0' || *s > '9') return -1;
        m = m*10 + *s++ - '0';
        if (h > 23 || m > 59) return -1;
        seen[h*60+m] = 1;
        if (!*s) break;
        if (*s++ != ',' || !*s) return -1;
    }
    int n = 0;
    for (int i = 0; i < LWR_DAY_MINUTES; ++i) if (seen[i]) out[n++] = i;
    return n;
}
// Index of most recent civil-clock boundary; previous_day is 1 before first time.
static inline int lwr_latest_slot(const int *times, int count, int now, int *previous_day) {
    *previous_day = 0;
    if (!times || count <= 0 || now < 0 || now >= LWR_DAY_MINUTES) return -1;
    for (int i=count-1;i>=0;--i) if (times[i]<=now) return i;
    *previous_day=1;
    return count-1;
}
#endif
