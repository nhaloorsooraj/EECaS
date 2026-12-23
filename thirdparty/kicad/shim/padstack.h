// Two enumerations of KiCad's pcbnew/padstack.h.
#pragma once

enum class PAD_DRILL_POST_MACHINING_MODE
{
    UNKNOWN,
    NOT_POST_MACHINED,
    COUNTERBORE,
    COUNTERSINK
};

enum class UNCONNECTED_LAYER_MODE
{
    KEEP_ALL,
    START_END_ONLY,
    REMOVE_ALL,
    REMOVE_EXCEPT_START_AND_END
};
