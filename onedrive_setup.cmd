@echo off
setlocal
chcp 65001 >nul
set "runtime=python"
python -I -c "import sys; sys.exit(sys.version_info < (3, 8))" >nul 2>&1
if not errorlevel 1 goto run
set "runtime=py -3"
py -3 -I -c "import sys; sys.exit(sys.version_info < (3, 8))" >nul 2>&1
if not errorlevel 1 goto run
echo Python 3.8+ is required: https://www.python.org/downloads/
pause
exit /b 1

:run
%runtime% -I -X utf8 "%~dp0tools\onedrive_setup.py"
set "result=%errorlevel%"
pause
exit /b %result%
