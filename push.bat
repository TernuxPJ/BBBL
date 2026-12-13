@echo off
setlocal
git config user.name "oryvexofficial" && git config user.email "oryvex_official@proton.me" && git add -A && git commit -m "release(v1.0.33): full audit, tray read-receipt fix, native PFP/font notifications, full-FPS optimization, and chunked voice/image/file transfer with live progress" && git push origin HEAD
if errorlevel 1 (
  echo Push failed or nothing to commit. Check git status above.
  pause
  exit /b 1
)
echo Successfully pushed BBBL v1.0.33!
pause
