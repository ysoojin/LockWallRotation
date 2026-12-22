#include <assert.h>
#include <stdio.h>
#include "../Schedule.h"
int main(void) {
    int times[LWR_DAY_MINUTES], prev;
    assert(lwr_parse_schedule("19:45,08:00,12:30,08:00",times)==3);
    assert(times[0]==480 && times[1]==750 && times[2]==1185);
    assert(lwr_latest_slot(times,3,0,&prev)==2 && prev==1);
    assert(lwr_latest_slot(times,3,479,&prev)==2 && prev==1);
    assert(lwr_latest_slot(times,3,480,&prev)==0 && prev==0);
    assert(lwr_latest_slot(times,3,749,&prev)==0 && prev==0);
    assert(lwr_latest_slot(times,3,750,&prev)==1 && prev==0);
    assert(lwr_latest_slot(times,3,1439,&prev)==2 && prev==0);
    assert(lwr_parse_schedule("00:00,23:59",times)==2);
    assert(times[0]==0 && times[1]==1439);
    assert(lwr_latest_slot(times,2,0,&prev)==0 && prev==0);
    assert(lwr_parse_schedule("07:00",times)==1);
    assert(lwr_latest_slot(times,1,419,&prev)==0 && prev==1);
    assert(lwr_latest_slot(times,1,420,&prev)==0 && prev==0);
    assert(lwr_parse_schedule("24:00",times)==-1);
    assert(lwr_parse_schedule("08:60",times)==-1);
    assert(lwr_parse_schedule("08:00,",times)==-1);
    assert(lwr_parse_schedule("08:0",times)==-1);
    assert(lwr_parse_schedule("",times)==-1);
    assert(lwr_parse_minute("00:00")==0);
    assert(lwr_parse_minute("23:59")==1439);
    assert(lwr_parse_minute("24:00")==-1);
    assert(lwr_parse_minute("7:00")==-1);
    assert(lwr_range_contains(480,750,480));
    assert(!lwr_range_contains(480,750,750));
    assert(lwr_range_contains(1320,360,0));
    assert(!lwr_range_contains(1320,360,360));
    assert(lwr_range_contains(0,0,100));
    assert(!lwr_ranges_overlap(480,750,750,900));
    assert(lwr_ranges_overlap(1320,360,0,120));
    assert(lwr_ranges_overlap(480,750,749,900));
    assert(lwr_ranges_overlap(0,0,750,900));
    int starts[]={480,780,1320};
    int ends[]={600,900,360};
    assert(lwr_range_or_last(starts,ends,3,660,&prev)==0 && prev==0);
    assert(lwr_range_or_last(starts,ends,3,780,&prev)==1 && prev==0);
    assert(lwr_range_or_last(starts,ends,3,60,&prev)==2 && prev==1);
    assert(lwr_range_or_last(starts,ends,3,420,&prev)==2 && prev==1);
    assert(lwr_range_or_last(starts,ends,3,480,&prev)==0 && prev==0);
    assert(lwr_interval_bucket(1000,1000,5)==0);
    assert(lwr_interval_bucket(1299.99,1000,5)==0);
    assert(lwr_interval_bucket(1300,1000,5)==1);
    assert(lwr_interval_bucket(1900,1000,5)==3);
    assert(lwr_interval_bucket(999,1000,5)==0);
    assert(lwr_interval_bucket(1000,1000,0)==-1);
    assert(lwr_interval_bucket(1000,1000,1441)==-1);
    assert(lwr_interval_bucket(1060,1000,1)==1);
    assert(lwr_interval_bucket(87400,1000,1440)==1);
    assert(lwr_interval_next_delay(1299,1000,5)==1.0);
    assert(lwr_interval_next_delay(1300,1000,5)==300.0);
    puts("Schedule and interval tests passed.");
}
