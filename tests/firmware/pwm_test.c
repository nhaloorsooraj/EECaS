#include <stdio.h>
#include "pico/stdlib.h"
#include "hardware/structs/pwm.h"
#include "hardware/structs/iobank0.h"
#include "hardware/resets.h"
#define W(a,v) (*(volatile uint32_t*)(a)=(v))
#define R(a) (*(volatile uint32_t*)(a))
#define P 0x40050000u
int main(void){
  stdio_init_all();
  unreset_block_wait(1u<<14);
  for(int i=2;i<16;i++){gpio_init(i);gpio_set_function(i,GPIO_FUNC_PWM);}
  W(P+0x14+4,38u<<4|3); W(P+0x14+0x10,65465); W(P+0x14+0xc,16366); W(P+0x14,1);          // slice 1
  W(P+0x28+4,1u<<4|5); W(P+0x28+0x10,999); W(P+0x28+0xc,250|600u<<16); W(P+0x28,1|2);     // slice 2 phase correct
  W(P+0x64+4,7u<<4); W(P+0x64+0x10,4999); W(P+0x64+0xc,1250|0u<<16); W(P+0x64,1|4);       // slice 5 inverted
  W(P+0x78+4,20u<<4); W(P+0x78+0x10,20000); W(P+0x78+0xc,20001|7u<<16); W(P+0x78,1|2|8);  // slice 6
  for(int i=0;i<60;i++){
    printf("%u %u %u %u %x\n",(unsigned)R(P+0x14+8),(unsigned)R(P+0x28+8),(unsigned)R(P+0x64+8),(unsigned)R(P+0x78+8),(unsigned)R(P+0xa4));
    W(P+0xa4,0xff);
    if(i%7==3) W(P+0x28+0xc,(i*13)|(i*9u)<<16);
    if(i%11==5) W(P+0x64,1|4|(i&1?0x40:0x80));
    if(i==30) W(P+0xa0,0x22); if(i==33) W(P+0xa0,0x66);
    if(i==40) W(P+0x78+4,3u<<4|1);
    if(i%3) sleep_us(777+i*31); else busy_wait_us(500+i*17);
  }
  puts("done"); while(1) sleep_ms(1);
}
