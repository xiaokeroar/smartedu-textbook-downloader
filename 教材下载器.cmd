@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

rem ASCII-only batch body for reliable parsing under any Windows code page.
where node >nul 2>nul
if errorlevel 1 (
  echo.
  echo [ERROR] Node.js 18 or newer was not found.
  echo Please install it from https://nodejs.org/ and run this file again.
  echo.
  if "%~1"=="" pause
  exit /b 1
)

rem The local layout nests the script in textbook-downloader\; the release zip is flat.
set "DOWNLOADER_SCRIPT=textbook-downloader\textbook-downloader.mjs"
if not exist "%DOWNLOADER_SCRIPT%" set "DOWNLOADER_SCRIPT=textbook-downloader.mjs"
if not exist "%DOWNLOADER_SCRIPT%" (
  echo.
  echo [ERROR] textbook-downloader.mjs was not found next to this launcher.
  echo.
  if "%~1"=="" pause
  exit /b 1
)

node "%DOWNLOADER_SCRIPT%" %*
set "DL_EXIT=%ERRORLEVEL%"

if "%~1"=="" (
  echo.
  pause
)
exit /b %DL_EXIT%
