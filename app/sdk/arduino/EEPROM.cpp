#include "EEPROM.h"
#include "hardware/flash.h"
#include "hardware/sync.h"
#include "pico/multicore.h"

#define PLACE (PICO_FLASH_SIZE_BYTES - FLASH_SECTOR_SIZE)

EEPROMClass EEPROM;

void EEPROMClass::begin(size_t size)
{
    _size = (size + FLASH_PAGE_SIZE - 1) & ~(size_t)(FLASH_PAGE_SIZE - 1);
    if (!_size || _size > FLASH_SECTOR_SIZE) _size = FLASH_SECTOR_SIZE;
    _data = (uint8_t *)realloc(_data, _size);
    memcpy(_data, (const void *)(XIP_BASE + PLACE), _size);
    _changed = false;
}

bool EEPROMClass::commit()
{
    if (!_data) return false;
    if (!_changed) return true;
    bool two = multicore_lockout_victim_is_initialized(1 - get_core_num());
    if (two) multicore_lockout_start_blocking();      /* the other core must not run from flash meanwhile */
    uint32_t was = save_and_disable_interrupts();
    flash_range_erase(PLACE, FLASH_SECTOR_SIZE);
    flash_range_program(PLACE, _data, _size);
    restore_interrupts(was);
    if (two) multicore_lockout_end_blocking();
    _changed = false;
    return true;
}
