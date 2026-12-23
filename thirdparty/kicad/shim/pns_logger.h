// KiCad's event recorder for bug reports, without the recording.
#pragma once
#include <vector>
#include <math/vector2d.h>

namespace PNS
{
class ITEM;
class SIZES_SETTINGS;

class LOGGER
{
public:
    enum EVENT_TYPE { EVT_START_ROUTE, EVT_START_DRAG, EVT_FIX, EVT_MOVE, EVT_ABORT, EVT_TOGGLE_VIA, EVT_UNFIX, EVT_START_MULTIDRAG };

    void Clear() {}
    void LogM( EVENT_TYPE, const VECTOR2I& = VECTOR2I(), std::vector<ITEM*> = {}, const SIZES_SETTINGS* = nullptr, int = 0 ) {}
    void Log( EVENT_TYPE, const VECTOR2I& = VECTOR2I(), const ITEM* = nullptr, const SIZES_SETTINGS* = nullptr, int = 0 ) {}
};
}
