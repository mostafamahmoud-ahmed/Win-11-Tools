@echo off
set "W11T=%~f0"
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath $env:W11T" & exit /b)
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0src\Win11Tools.ps1"
if errorlevel 1 pause
