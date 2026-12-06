@echo off
setlocal EnableExtensions
title Stremio dual-boot laptop information collector

net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo Requesting administrator rights so all hardware details can be read...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo.
echo Running the read-only collector. This can take 10-30 seconds...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Collect-LaptopInfo.ps1"

if errorlevel 1 (
    echo.
    echo The collector reported an error. Try right-clicking this .bat file and choosing
    echo "Run as administrator".
)

echo.
pause
