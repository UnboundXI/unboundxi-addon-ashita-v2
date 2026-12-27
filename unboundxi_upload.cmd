@echo off
setlocal EnableExtensions DisableDelayedExpansion
title UnboundXI upload
if "%~1"=="" exit /b 1
if "%~2"=="" exit /b 1
cd /d "%~1\%~2" || exit /b 1
echo UnboundXI is sending your character. This window closes by itself.
set "curl=%SystemRoot%\System32\curl.exe"
set "ping=%SystemRoot%\System32\ping.exe"
set /a idle=0

:next
if exist "stop" goto finish
set "job="
for %%F in (ux-*.job) do if not defined job set "job=%%~nF"
if not defined job goto rest
set /a idle=0
ren "%job%.job" "%job%.cfg" || goto rest
"%curl%" -q -K "%job%.cfg"
if errorlevel 1 (>"%job%.tmp" echo failed) else (>"%job%.tmp" echo ok)
del /q "%job%.cfg" 2>nul
ren "%job%.tmp" "%job%.done"
goto next

:rest
set /a idle+=1
if %idle% geq 90 goto finish
"%ping%" -n 2 127.0.0.1 >nul
goto next

:finish
del /q ux-* stop 2>nul
cd /d "%~1"
rd "%~2" 2>nul
exit /b 0
