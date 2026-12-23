#ifndef LWR_IMAGE_LAYOUT_H
#define LWR_IMAGE_LAYOUT_H
#include <math.h>
typedef enum { LWRFit, LWRFill, LWRStretch, LWRManual } LWRImageMode;
typedef struct { double x, y, width, height; } LWRImageRect;
static inline double lwr_clamp(double v, double lo, double hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}
static inline double lwr_zoom(double z) {
    return isfinite(z) ? lwr_clamp(z, 0.5, 8.0) : 1.0;
}
static inline LWRImageRect lwr_image_rect(double iw, double ih, double cw, double ch,
                                         LWRImageMode mode, double zoom, double ox, double oy) {
    if (!(iw>0 && ih>0 && cw>0 && ch>0) ||
        !isfinite(iw) || !isfinite(ih) || !isfinite(cw) || !isfinite(ch))
        return (LWRImageRect){0,0,0,0};
    if (mode == LWRStretch) return (LWRImageRect){0,0,cw,ch};
    double scale = mode == LWRFill ? fmax(cw/iw,ch/ih) : fmin(cw/iw,ch/ih);
    if (mode == LWRManual) scale *= lwr_zoom(zoom);
    double w=iw*scale, h=ih*scale;
    double x=(cw-w)/2, y=(ch-h)/2;
    if (mode == LWRManual) {
        double dx=fabs(x), dy=fabs(y);
        x+=lwr_clamp(isfinite(ox)?ox*cw:0,-dx,dx);
        y+=lwr_clamp(isfinite(oy)?oy*ch:0,-dy,dy);
    }
    return (LWRImageRect){x,y,w,h};
}
#endif
