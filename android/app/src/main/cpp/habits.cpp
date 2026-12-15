#include <stdint.h>
#define TL extern "C" __attribute__((visibility("default")))
// Civil day indices start on Thursday 1970-01-01. No timezone arithmetic here.
TL int32_t tl_due(int32_t day,int32_t start,int32_t interval,int32_t mask) {
    if(day<start || interval<1) return 0;
    int weekday=((day+3)%7+7)%7;
    return ((day-start)%interval==0 && (mask & (1<<weekday))) ? 1:0;
}
// 1 complete, -1 missed, 0 rest/paused/open.
TL int32_t tl_streak(int32_t prior,int32_t outcome) {
    return outcome>0 ? prior+1 : outcome<0 ? 0 : prior;
}
TL int32_t tl_badges(int32_t best,int32_t total) {
    int bits=total>0;
    const int thresholds[]={7,21,30,100,365};
    for(int i=0;i<5;i++) if(best>=thresholds[i]) bits|=2<<i;
    return bits;
}
TL int32_t tl_focus(int32_t elapsed,int32_t work,int32_t rest) {
    if(elapsed<0 || work<=0 || rest<0)return 0;
    const int cycle=work+rest,tail=elapsed%cycle;
    return elapsed/cycle*work+(tail<work?tail:work);
}
