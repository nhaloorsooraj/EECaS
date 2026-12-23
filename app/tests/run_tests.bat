@echo off
rem Runs all GUI tests and writes tests\log.txt. Shows only what failed and the result.
rem   run_tests.bat          everything
rem   run_tests.bat tabs     one function of gui_test.gd
setlocal
cd /d "%~dp0.."
if "%GODOT%"=="" for %%f in ("%~dp0..\..\tools\godot\Godot_v4*_console.exe" "%~dp0..\..\..\tools\godot\Godot_v4*_console.exe") do set "GODOT=%%~ff"
if "%GODOT%"=="" set "GODOT=godot"
set "LOG=tests\log.txt"
rem The test window stays off the screen and takes no focus.
(echo [display]& echo.& echo window/size/no_focus=true& echo window/size/mode=0) > override.cfg
"%GODOT%" --headless --path . --import > "%LOG%" 2>&1
"%GODOT%" --headless --path . --import > "%LOG%" 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 -Godot "%GODOT%" -Log "%LOG%" -Only "%~1"
del override.cfg components\gui_test*.tscn components\tmp_102.tscn 2>nul
findstr /b /c:"FAIL" /c:"SCRIPT ERROR" "%LOG%" && echo NOT PASSED>> "%LOG%" || findstr /b /c:"ALL PASSED" "%LOG%"
findstr /e /c:" FAILED" "%LOG%"
echo Log: app\%LOG%
findstr /b /c:"NOT PASSED" "%LOG%" >nul && exit /b 1
findstr /b /c:"ALL PASSED" "%LOG%" >nul
