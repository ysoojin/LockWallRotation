#ifndef LWR_SCHEDULE_H
#define LWR_SCHEDULE_H
#include <stddef.h>
#include <string.h>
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
// HH:mm, exact local-clock minute.
static inline int lwr_parse_minute(const char *s) {
    if (!s || strlen(s)!=5 || s[2]!=':') return -1;
    for (int i=0;i<5;i++) if (i!=2 && (s[i]<'0'||s[i]>'9')) return -1;
    int h=(s[0]-'0')*10+s[1]-'0', m=(s[3]-'0')*10+s[4]-'0';
    return h<24 && m<60 ? h*60+m : -1;
}
// Half-open daily range [start,end); identical endpoints mean 24 hours.
static inline int lwr_range_contains(int start, int end, int minute) {
    if (start<0 || start>=1440 || end<0 || end>=1440 || minute<0 || minute>=1440) return 0;
    if (start==end) return 1;
    return start<end ? (minute>=start && minute<end) : (minute>=start || minute<end);
}
static inline int lwr_ranges_overlap(int a, int b, int c, int d) {
    return lwr_range_contains(a,b,c) || lwr_range_contains(c,d,a);
}
// Hold the most recently started wallpaper in a gap.
static inline int lwr_range_or_last(const int *starts, const int *ends, int count, int now, int *previous_day) {
    int last=lwr_latest_slot(starts,count,now,previous_day);
    if(last<0 || !ends) return last;
    for(int offset=0;offset<count;offset++) {
        int i=(last-offset+count)%count;
        if(lwr_range_contains(starts[i],ends[i],now)){
            *previous_day=starts[i]>now;
            return i;
        }
    }
    return last;
}
// Interval mode is anchored at activation, independent of civil-clock schedules.
// A backward clock correction before the anchor keeps the initial slot.
static inline long long lwr_interval_bucket(double now, double anchor, int minutes) {
    if (!(now>=0.0) || !(anchor>=0.0) || now>1e15 || anchor>1e15 || minutes<1 || minutes>1440) return -1;
    if (now<=anchor) return 0;
    return (long long)((now-anchor)/(minutes*60.0));
}
static inline double lwr_interval_next_delay(double now, double anchor, int minutes) {
    long long bucket=lwr_interval_bucket(now,anchor,minutes);
    if (bucket<0) return 5.0;
    double delay=anchor+(bucket+1)*minutes*60.0-now;
    return delay>0.0 ? delay : 0.05;
}
// Index of the next strictly later daily start, wrapping at midnight.
static inline int lwr_next_start(const int *starts, int count, int minute) {
    if (!starts || count<=0 || minute<0 || minute>=1440) return -1;
    for (int i=0;i<count;i++) if (starts[i]>minute) return i;
    return 0;
}
// Boundary-aware timer with a five-minute fallback and a prefetch about one minute early.
// A newly applied slot may need a short second pass to prepare the following one.
static inline double lwr_adaptive_refresh_delay(double boundary, int needsPreparation, int changedSlot, double retry) {
    double delay=300.0;
    if (boundary>0.0) {
        double target=boundary;
        if (needsPreparation && boundary>60.1) target=boundary-60.0+0.05;
        else if (needsPreparation && changedSlot && boundary>0.75) target=0.5;
        if (target<delay) delay=target;
    }
    if (retry>0.0 && retry<delay) delay=retry;
    return delay>0.05 ? delay : 0.05;
}
#endif
