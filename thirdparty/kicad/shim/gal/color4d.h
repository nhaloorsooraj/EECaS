#pragma once
namespace KIGFX
{
enum EDA_COLOR_NAMES { UNSPECIFIED_COLOR, BLUE, CYAN, GREEN, LIGHTBLUE, LIGHTCYAN, LIGHTGRAY, LIGHTGREEN, LIGHTRED, LIGHTYELLOW, MAGENTA, RED, WHITE, YELLOW };
struct COLOR4D
{
    double r = 0, g = 0, b = 0, a = 1;
    COLOR4D() {}
    COLOR4D( double aR, double aG, double aB, double aA ) : r( aR ), g( aG ), b( aB ), a( aA ) {}
    template <typename T> COLOR4D( T ) {}
    COLOR4D WithAlpha( double ) const { return *this; }
};
}
using KIGFX::COLOR4D;
using namespace KIGFX;
