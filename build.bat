@echo off
chcp 65001 >nul
cd /d "%~dp0"
where gcc >nul 2>nul || set "PATH=C:\Program Files\CodeBlocks\MinGW\bin;%PATH%"
gcc -O2 -Wall -static -s -mwindows -o PUKEY_Trainer.exe src\trainer.c
if errorlevel 1 (echo 編譯失敗 & pause & exit /b 1)
echo 完成：PUKEY_Trainer.exe
pause
