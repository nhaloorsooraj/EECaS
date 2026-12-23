@echo off
rem Builds every program of engines and thirdparty into app\bin with MinGW-w64 (gcc, g++). CMakeLists.txt does the same on any system.
rem   build.bat            Optional argument: another output folder.
setlocal enabledelayedexpansion
cd /d "%~dp0"
set OUT=%~1
if "%OUT%"=="" set OUT=app\bin
if not exist "%OUT%" mkdir "%OUT%"
set K=thirdparty\kicad
set FILES=
for %%f in (engines\rp2040\*.c) do if /i not "%%~nxf"=="main.c" if /i not "%%~nxf"=="vcd.c" set FILES=!FILES! %%f
for %%f in (engines\avr\*.c thirdparty\simavr\sim\*.c thirdparty\lua\*.c engines\api\*.c engines\debug\*.c engines\icsim\src\*.c engines\icsim\models\*.c) do set FILES=!FILES! %%f
gcc -O2 -std=gnu11 -Ithirdparty\simavr\sim -shared -static-libgcc -o "%OUT%\rp2040emu.dll" !FILES! || exit /b 1
gcc -O2 engines\bridge\emu_bridge.c -Iengines\api "%OUT%\rp2040emu.dll" -o "%OUT%\emu_bridge.exe" || exit /b 1
gcc -O2 -std=c11 -static-libgcc engines\spice\spice_run.c engines\spice\guard.c -o "%OUT%\spice_run.exe" || exit /b 1
gcc -O2 -std=c11 -static-libgcc engines\router\autoplace.c -o "%OUT%\autoplace.exe" -lm || exit /b 1
gcc -O3 -std=gnu11 -fopenmp -static engines\router\autoroute.c -o "%OUT%\autoroute.exe" -lm -lgomp -ldl || exit /b 1
set FILES=
for %%f in (engines\models3d\*.c) do set FILES=!FILES! %%f
gcc -O2 -std=c11 -static-libgcc !FILES! -o "%OUT%\part_model.exe" -lm || exit /b 1
set FILES=
for %%f in (%K%\calculator\*.cpp %K%\calculator\transline_calculations\*.cpp) do set FILES=!FILES! %%f
g++ -O2 -std=c++20 -w -static -D_USE_MATH_DEFINES -I%K%\calculator !FILES! -o "%OUT%\kicad_calc.exe" || exit /b 1
set FILES=
for %%f in (%K%\thirdparty\zint\backend\*.c) do set FILES=!FILES! %%f
gcc -O2 -w -static -DZINT_NO_PNG -DZINT_VERSION=\"kicad\" -I%K%\thirdparty\zint\backend %K%\barcode\barcode.c !FILES! -o "%OUT%\barcode.exe" -lm || exit /b 1
rem KiCad's router takes minutes to compile, so it is only built when it is missing. Delete it to build it again.
if not exist "%OUT%\pns_router.exe" (
	set FILES=
	for /r %K% %%f in (*.cpp) do (
		set ONE=%%f
		if "!ONE:\kicad\calculator\=!"=="!ONE!" set FILES=!FILES! "%%f"
	)
	g++ -O2 -std=c++20 -w -ffp-contract=off -static -D_USE_MATH_DEFINES -DUSINGZ=0 -I%K%\router -I%K% -I%K%\include -I%K%\kimath\include -I%K%\core\include -I%K%\thirdparty\rtree -I%K%\thirdparty\clipper2\Clipper2Lib\include -I%K%\shim -o "%OUT%\pns_router.exe" !FILES! || exit /b 1
)
echo Built %OUT%
