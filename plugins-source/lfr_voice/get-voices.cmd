@echo off
rem Downloads the voices for Leonida First Responder. Close the game first, then double-click this file.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0get-voices.ps1"
pause
