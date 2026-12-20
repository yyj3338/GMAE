@echo off
rem GMAE launcher: double-click to run the game.
rem Looks for Godot 4.8 in ..\Godot48, this folder, or PATH.
setlocal
cd /d "%~dp0"

set "GODOT="
if exist "..\Godot48\Godot_v4.8-stable_win64_console.exe" set "GODOT=..\Godot48\Godot_v4.8-stable_win64_console.exe"
if not defined GODOT if exist "Godot_v4.8-stable_win64_console.exe" set "GODOT=Godot_v4.8-stable_win64_console.exe"
if not defined GODOT if exist "..\Godot_v4.8-stable_win64_console.exe" set "GODOT=..\Godot_v4.8-stable_win64_console.exe"
if not defined GODOT (
    where godot.exe >nul 2>nul
    if not errorlevel 1 set "GODOT=godot.exe"
)

if not defined GODOT (
    echo [GMAE] Godot 4.8 not found.
    echo Put Godot 4.8 in ..\Godot48\ or add godot to PATH.
    pause
    exit /b 1
)

echo [GMAE] Godot: %GODOT%
echo [GMAE] Project: %CD%
"%GODOT%" --path "%CD%" "res://scenes/main.tscn" %*
if errorlevel 1 (
    echo.
    echo [GMAE] Game exited with code %ERRORLEVEL%.
    pause
)
