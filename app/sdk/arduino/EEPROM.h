/* EEPROM.h - bytes that stay without power, in the last 4 KB of the flash. begin(size) first, commit() writes the changes. */
#ifndef EEPROM_h
#define EEPROM_h
#include "Arduino.h"

class EEPROMClass {
public:
    void begin(size_t size = 4096);
    bool commit();
    bool end() { return commit(); }
    uint8_t read(int at) { return at >= 0 && at < (int)_size ? _data[at] : 0xff; }
    void write(int at, uint8_t v) { if (at >= 0 && at < (int)_size && _data[at] != v) { _data[at] = v; _changed = true; } }
    void update(int at, uint8_t v) { write(at, v); }
    size_t length() { return _size; }
    template <class T> T &get(int at, T &v) { for (size_t i = 0; i < sizeof v; i++) ((uint8_t *)&v)[i] = read(at + i); return v; }
    template <class T> const T &put(int at, const T &v) { for (size_t i = 0; i < sizeof v; i++) write(at + i, ((const uint8_t *)&v)[i]); return v; }
private:
    uint8_t *_data = NULL;
    size_t _size = 0;
    bool _changed = false;
};

extern EEPROMClass EEPROM;
#endif
