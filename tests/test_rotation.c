#include <assert.h>
#include <stdio.h>
#include "../Rotation.h"
int main(void) {
    assert(lwr_next(0,SIZE_MAX,0,0)==SIZE_MAX);
    assert(lwr_next(1,0,1,99)==0);
    assert(lwr_next(4,SIZE_MAX,0,0)==0);
    assert(lwr_next(4,0,0,0)==1);
    assert(lwr_next(4,3,0,0)==0);
    assert(lwr_next(4,SIZE_MAX,1,7)==3);
    for(size_t current=0; current<10; current++) {
        int seen[10]={0};
        for(uint32_t n=0;n<99;n++) {
            size_t next=lwr_next(10,current,1,n);
            assert(next<10 && next!=current);
            seen[next]=1;
        }
        for(size_t j=0;j<10;j++) assert(seen[j]==(j!=current));
    }
    puts("Rotation logic: all tests passed.");
}
