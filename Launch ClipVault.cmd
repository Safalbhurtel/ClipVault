@echo off
cd /d "%~dp0"
python tools\preview.py --open
if errorlevel 1 pause
