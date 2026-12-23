#include "../ImageLayout.h"
#include <assert.h>
#include <stdio.h>
static void eq(double a, double b) { assert(fabs(a-b)<0.00001); }
int main(void) {
    LWRImageRect r=lwr_image_rect(400,200,100,200,LWRFit,1,0,0);
    eq(r.x,0); eq(r.y,75); eq(r.width,100); eq(r.height,50);
    r=lwr_image_rect(400,200,100,200,LWRFill,1,0,0);
    eq(r.x,-150); eq(r.y,0); eq(r.width,400); eq(r.height,200);
    r=lwr_image_rect(400,200,100,200,LWRStretch,1,0,0);
    eq(r.x,0); eq(r.y,0); eq(r.width,100); eq(r.height,200);
    r=lwr_image_rect(100,400,100,200,LWRFit,1,0,0);
    eq(r.x,25); eq(r.y,0); eq(r.width,50); eq(r.height,200);
    r=lwr_image_rect(400,200,100,200,LWRManual,4,9,0);
    eq(r.x,0); eq(r.y,0); eq(r.width,400); eq(r.height,200);
    r=lwr_image_rect(400,200,100,200,LWRManual,4,-9,0);
    eq(r.x,-300);
    r=lwr_image_rect(100,200,100,200,LWRManual,NAN,NAN,INFINITY);
    eq(r.x,0); eq(r.y,0); eq(r.width,100); eq(r.height,200);
    r=lwr_image_rect(0,200,100,200,LWRFit,1,0,0); eq(r.width,0);
    eq(lwr_zoom(0),0.5); eq(lwr_zoom(99),8);
    puts("Image layout tests passed");
}
