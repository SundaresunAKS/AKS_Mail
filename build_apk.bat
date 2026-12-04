@echo off
rem Builds the release APK with the toolchain in C:\devToolsAndroid.
rem   build_apk.bat            build only
rem   build_apk.bat install    build, then install on the connected phone (adb)
setlocal
call C:\devToolsAndroid\env.bat
cd /d "%~dp0"

call flutter pub get || goto :error
call flutter build apk --release || goto :error

echo.
echo APK: %~dp0build\app\outputs\flutter-apk\app-release.apk

if /i "%~1"=="install" (
    adb install -r "build\app\outputs\flutter-apk\app-release.apk" || goto :error
)
goto :end

:error
echo.
echo Build failed - see the messages above.
pause

:end
endlocal
