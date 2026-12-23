/* Flash is ordinary memory here. For libraries and sketches written for AVR. */
#ifndef ARDUINO_PGMSPACE_H
#define ARDUINO_PGMSPACE_H
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#define PROGMEM
#define PGM_P const char *
#define PGM_VOID_P const void *
#define PSTR(s) (s)
typedef char prog_char;
#define pgm_read_byte(a)  (*(const uint8_t *)(a))
#define pgm_read_word(a)  (*(const uint16_t *)(a))
#define pgm_read_dword(a) (*(const uint32_t *)(a))
#define pgm_read_float(a) (*(const float *)(a))
#define pgm_read_ptr(a)   (*(const void *const *)(a))
#define pgm_read_byte_near  pgm_read_byte
#define pgm_read_word_near  pgm_read_word
#define pgm_read_dword_near pgm_read_dword
#define pgm_read_float_near pgm_read_float
#define strlen_P strlen
#define strcpy_P strcpy
#define strncpy_P strncpy
#define strcat_P strcat
#define strcmp_P strcmp
#define strncmp_P strncmp
#define strstr_P strstr
#define strcasecmp_P strcasecmp
#define memcpy_P memcpy
#define memcmp_P memcmp
#define sprintf_P sprintf
#define snprintf_P snprintf
#define vsnprintf_P vsnprintf
#define printf_P printf
#endif
