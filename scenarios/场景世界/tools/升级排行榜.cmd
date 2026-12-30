@echo off
python -I -X utf8 "%~dp0upgrade_leaderboard.py"
if errorlevel 1 pause
