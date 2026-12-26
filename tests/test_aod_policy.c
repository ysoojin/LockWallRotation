#include "../AODPolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(lwr_hide_aod_wallpaper(false,3,false,false));
    assert(!lwr_hide_aod_wallpaper(true,3,true,true));
    assert(!lwr_hide_aod_wallpaper(false,1,true,true));
    assert(!lwr_hide_aod_wallpaper(false,2,true,true));
    assert(!lwr_hide_aod_wallpaper(false,0,false,false));
    assert(lwr_hide_aod_wallpaper(false,-1,true,true));
    assert(!lwr_hide_aod_wallpaper(false,-1,true,false));
    assert(!lwr_hide_aod_wallpaper(false,-1,false,true));
    puts("AOD wallpaper policy tests passed");
}
