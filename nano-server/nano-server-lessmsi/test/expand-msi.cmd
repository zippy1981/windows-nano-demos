@echo off
rem Runs inside the lessmsi container: downloads an MSI, extracts it and copies the expected program to found.bin.
rem Usage: expand-msi.cmd <url> <program>
curl.exe -fsSL --retry 3 --retry-delay 5 -o "%TEMP%\app.msi" "%~1" || exit /b 1
rem The trailing backslash makes lessmsi read this as the folder to extract to. It is unquoted, because \" is an escaped quote.
lessmsi.exe x "%TEMP%\app.msi" C:\Users\ContainerUser\x\ || exit /b 1
for /f "delims=" %%f in ('dir /s /b /a-d "C:\Users\ContainerUser\x\%~2"') do (
    copy /y "%%f" C:\Users\ContainerUser\found.bin >nul || exit /b 1
    echo FOUND %%f
    exit /b 0
)
echo %~2 is not among the extracted files
exit /b 1
