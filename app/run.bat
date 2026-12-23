@echo off
rem Starts EECaS without opening the Godot editor. Godot is looked for in tools\godot, beside this repository or in it, then in the PATH.
setlocal
for %%f in ("%~dp0..\..\tools\godot\Godot_v4*_win64.exe" "%~dp0..\tools\godot\Godot_v4*_win64.exe") do if exist "%%~ff" set "GODOT=%%~ff"
if "%GODOT%"=="" set "GODOT=godot"
start "" "%GODOT%" --path "%~dp0."
