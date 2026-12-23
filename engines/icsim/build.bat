@echo off
rem Builds and runs the tests of the IC engine. The workbench gets it through build.bat.
setlocal enabledelayedexpansion
cd /d "%~dp0"
set FILES=
for %%f in (src\*.c models\*.c) do set FILES=!FILES! %%f
gcc -O2 -std=c11 -Wall -Wextra -static-libgcc !FILES! tests\test.c -o tests\test.exe -lm || exit /b 1
tests\test.exe
