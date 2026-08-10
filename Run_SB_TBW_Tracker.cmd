@echo off
setlocal
cd /d "%~dp0"
start "" wscript.exe //B "%~dp0Run_SB_TBW_Tracker.vbs"
exit /b 0
