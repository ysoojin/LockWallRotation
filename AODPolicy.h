#ifndef LWR_AOD_POLICY_H
#define LWR_AOD_POLICY_H
#include <stdbool.h>
// SpringBoard's backlight state 3 is its always-on state on iOS 17.
// Unknown values deliberately use the dim flag only if the state is unavailable.
static inline bool lwr_hide_aod_wallpaper(bool showAOD, long state, bool dimKnown, bool dim) {
    if (showAOD) return false;
    if (state >= 0) return state == 3;
    return dimKnown && dim;
}
#endif
