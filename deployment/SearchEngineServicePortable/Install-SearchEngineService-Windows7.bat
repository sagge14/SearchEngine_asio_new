@echo off
setlocal EnableExtensions DisableDelayedExpansion

set "PACKAGE_ROOT=%~dp0"
REM Every exit path owns its temp files, including failures before instance setup.
REM DEL with an empty quoted path deletes files in the current directory.
set "INSTANCE_TEMP=%TEMP%\SearchEngineService-Instance-%RANDOM%-%RANDOM%.txt"
set "CONFIG_TEMP=%TEMP%\SearchEngineService-Settings-%RANDOM%-%RANDOM%.json"
set "ENDPOINT_TEMP=%TEMP%\SearchEngineService-Endpoint-%RANDOM%-%RANDOM%.txt"
set "HELPER_OUTPUT=%TEMP%\SearchEngineService-Helper-%RANDOM%-%RANDOM%.txt"
set "HELPER=%PACKAGE_ROOT%tools\SearchEngineConfig.exe"
set "SERVICE_INSTANCE=default"
if exist "%PACKAGE_ROOT%ServiceInstance.cmd" call "%PACKAGE_ROOT%ServiceInstance.cmd"
set "VALIDATE_ONLY=0"
set "SKIP_VC_REDIST=0"
set "INSTANCE_FROM_ARGS=0"
set "LOCAL_MACHINE_INSTALL=0"
set "LOCAL_AUTH_MODE=required"
set "LOCAL_AUTH_SELECTED=0"
set "LOCAL_INITIAL_UPDATE_EXIT=0"
set "CRT_READY=0"
set "UI_LANGUAGE=auto"
set "BAD_ARG="

:PARSE_ARGS
if "%~1"=="" goto :ARGS_DONE
if /I "%~1"=="/AuthRequired" (
    if "%LOCAL_AUTH_SELECTED%"=="1" goto :LOCAL_MACHINE_ARGUMENT_CONFLICT
    set "LOCAL_AUTH_MODE=required"
    set "LOCAL_AUTH_SELECTED=1"
    shift
    goto :PARSE_ARGS
)
if /I "%~1"=="/NoAuth" (
    if "%LOCAL_AUTH_SELECTED%"=="1" goto :LOCAL_MACHINE_ARGUMENT_CONFLICT
    set "LOCAL_AUTH_MODE=none"
    set "LOCAL_AUTH_SELECTED=1"
    shift
    goto :PARSE_ARGS
)
if /I "%~1"=="/validate" (
    set "VALIDATE_ONLY=1"
    shift
    goto :PARSE_ARGS
)
if /I "%~1"=="/SkipVcRedist" (
    set "SKIP_VC_REDIST=1"
    shift
    goto :PARSE_ARGS
)
if /I "%~1"=="/LocalMachine" (
    set "LOCAL_MACHINE_INSTALL=1"
    shift
    goto :PARSE_ARGS
)
set "ARG=%~1"
if "%ARG:~0,1%"=="/" (
    set "BAD_ARG=%~1"
    goto :UNKNOWN_ARGUMENT
)
if "%INSTANCE_FROM_ARGS%"=="1" (
    set "BAD_ARG=%~1"
    goto :UNKNOWN_ARGUMENT
)
set "SERVICE_INSTANCE=%~1"
set "INSTANCE_FROM_ARGS=1"
shift
goto :PARSE_ARGS

:ARGS_DONE
if "%LOCAL_AUTH_SELECTED%"=="1" if not "%LOCAL_MACHINE_INSTALL%"=="1" goto :LOCAL_MACHINE_ARGUMENT_CONFLICT
if "%LOCAL_MACHINE_INSTALL%"=="1" if "%VALIDATE_ONLY%"=="1" goto :LOCAL_MACHINE_ARGUMENT_CONFLICT
set "TARGET_ARCH={{ARCHITECTURE}}"
set "SETTINGS_TEMPLATE=%PACKAGE_ROOT%data\Settings.json"
set "VC_REDIST=%PACKAGE_ROOT%prerequisites\{{VC_REDIST_FILE}}"

if not exist "%PACKAGE_ROOT%app\SearchEngine.exe" goto :PACKAGE_MISSING
if not exist "%HELPER%" goto :PACKAGE_MISSING
if not exist "%PACKAGE_ROOT%ServiceInstance.cmd" goto :PACKAGE_MISSING
if not exist "%SETTINGS_TEMPLATE%" goto :PACKAGE_MISSING
if not exist "%PACKAGE_ROOT%data\OEM866.INI" goto :PACKAGE_MISSING
if not exist "%VC_REDIST%" goto :PACKAGE_MISSING
if not exist "%PACKAGE_ROOT%Verify-Package.bat" goto :PACKAGE_MISSING

call "%PACKAGE_ROOT%Verify-Package.bat" /quiet
if errorlevel 1 goto :PACKAGE_DAMAGED

if "%VALIDATE_ONLY%"=="1" (
    set "UI_LANGUAGE=en"
    goto :INSTANCE_READY
)

REM Runtime must be present before SearchEngineConfig.exe. Probe files first so
REM a missing CRT does not show a Windows DLL dialog. /LocalMachine never skips
REM this step; only an explicit /SkipVcRedist flag does.
fsutil.exe dirty query %SystemDrive% >nul 2>&1
if errorlevel 1 goto :NOT_ADMIN
call :ENSURE_VC_RUNTIME
if errorlevel 1 goto :FAILED

if "%LOCAL_MACHINE_INSTALL%"=="1" goto :LOCAL_MACHINE_INSTANCE
if "%INSTANCE_FROM_ARGS%"=="1" goto :SELECT_LANGUAGE_ONLY
"%HELPER%" choose-instance --default "%SERVICE_INSTANCE%" --output "%INSTANCE_TEMP%"
if errorlevel 1 goto :HELPER_FAILED
for /f "usebackq tokens=1,* delims==" %%A in ("%INSTANCE_TEMP%") do set "SELECTED_%%A=%%B"
del /Q "%INSTANCE_TEMP%" >nul 2>&1
if not defined SELECTED_instance goto :HELPER_FAILED
if not defined SELECTED_language goto :HELPER_FAILED
set "SERVICE_INSTANCE=%SELECTED_instance%"
set "UI_LANGUAGE=%SELECTED_language%"
goto :INSTANCE_READY

:LOCAL_MACHINE_INSTANCE
if "%INSTANCE_FROM_ARGS%"=="1" goto :LOCAL_MACHINE_ARGUMENT_CONFLICT
set "UI_LANGUAGE=ru"
"%HELPER%" system-info > "%INSTANCE_TEMP%"
if errorlevel 1 goto :HELPER_FAILED
for /f "usebackq tokens=1,* delims==" %%A in ("%INSTANCE_TEMP%") do set "LOCAL_%%A=%%B"
del /Q "%INSTANCE_TEMP%" >nul 2>&1
if not defined LOCAL_current_year goto :HELPER_FAILED
set "SERVICE_INSTANCE=%LOCAL_current_year%"
goto :INSTANCE_READY

:SELECT_LANGUAGE_ONLY
"%HELPER%" choose-language --output "%INSTANCE_TEMP%"
if errorlevel 1 goto :HELPER_FAILED
for /f "usebackq tokens=1,* delims==" %%A in ("%INSTANCE_TEMP%") do set "SELECTED_%%A=%%B"
del /Q "%INSTANCE_TEMP%" >nul 2>&1
if not defined SELECTED_language goto :HELPER_FAILED
set "UI_LANGUAGE=%SELECTED_language%"

:INSTANCE_READY
echo(%SERVICE_INSTANCE%| findstr.exe /R /X "[A-Za-z0-9][A-Za-z0-9_-]*" >nul
if errorlevel 1 goto :INVALID_INSTANCE
if not "%SERVICE_INSTANCE:~32,1%"=="" goto :INVALID_INSTANCE
if /I "%SERVICE_INSTANCE%"=="default" (
    set "SERVICE_NAME=SearchEngineService"
    set "DISPLAY_NAME=Search Engine ASIO Server"
) else (
    set "SERVICE_NAME=SearchEngineService-%SERVICE_INSTANCE%"
    set "DISPLAY_NAME=Search Engine ASIO Server (%SERVICE_INSTANCE%)"
)
set "FIREWALL_RULE=%SERVICE_NAME% TCP"
set "DATA_DIR=%ProgramData%\%SERVICE_NAME%"
set "APP_ROLLBACK_READY=0"
set "RUNTIME_TX_READY=0"
set "RUNTIME_TX_APPLIED=0"
set "RUNTIME_APPLY_BEFORE_MUTATION=0"
set "REINSTALL=0"
set "BACKUP_MODE=none"

if /I "%TARGET_ARCH%"=="x86" goto :SET_X86_ROOT
set "PROGRAM_ROOT=%ProgramW6432%"
if "%PROGRAM_ROOT%"=="" set "PROGRAM_ROOT=%ProgramFiles%"
goto :ROOT_READY

:SET_X86_ROOT
set "PROGRAM_ROOT=%ProgramFiles%"
if not "%ProgramFiles(x86)%"=="" set "PROGRAM_ROOT=%ProgramFiles(x86)%"

:ROOT_READY
set "INSTALL_ROOT=%PROGRAM_ROOT%\%SERVICE_NAME%"
set "INSTALLED_BIN=%INSTALL_ROOT%\bin"
set "INSTALLED_TOOLS=%INSTALL_ROOT%\tools"

call :UI install.header "%TARGET_ARCH%" "%SERVICE_INSTANCE%" "%SERVICE_NAME%"

"%HELPER%" system-info > "%HELPER_OUTPUT%"
if errorlevel 1 goto :HELPER_FAILED
for /f "usebackq tokens=1,* delims==" %%A in ("%HELPER_OUTPUT%") do set "SYS_%%A=%%B"
"%HELPER%" inspect --settings "%SETTINGS_TEMPLATE%" > "%HELPER_OUTPUT%"
for /f "usebackq tokens=1,* delims==" %%A in ("%HELPER_OUTPUT%") do set "TPL_%%A=%%B"
del /Q "%HELPER_OUTPUT%" >nul 2>&1
if not defined SYS_recommended_threads goto :HELPER_FAILED
if not defined TPL_port goto :HELPER_FAILED

if "%VALIDATE_ONLY%"=="1" goto :VALIDATED

fsutil.exe dirty query %SystemDrive% >nul 2>&1
if errorlevel 1 goto :NOT_ADMIN

sc.exe query "%SERVICE_NAME%" >nul 2>&1
if errorlevel 1 goto :CLEAN_DESTINATION_CHECK
if "%LOCAL_MACHINE_INSTALL%"=="1" goto :LOCAL_MACHINE_ALREADY_INSTALLED
set "REINSTALL=1"
"%HELPER%" inspect --settings "%DATA_DIR%\Settings.json" > "%HELPER_OUTPUT%" 2>nul
if errorlevel 1 goto :OLD_SETTINGS_INSPECTED
for /f "usebackq tokens=1,* delims==" %%A in ("%HELPER_OUTPUT%") do set "OLD_%%A=%%B"
:OLD_SETTINGS_INSPECTED
del /Q "%HELPER_OUTPUT%" >nul 2>&1
call :UI install.existing
call :CHOICE 12
if errorlevel 2 goto :CANCELLED
call :CHOOSE_BACKUP
if errorlevel 1 goto :CANCELLED
goto :CONFIGURE

:CLEAN_DESTINATION_CHECK
set "LEFTOVER_DIRECTORIES=0"
call :CHECK_EMPTY_DIRECTORY "%INSTALL_ROOT%"
if errorlevel 1 set "LEFTOVER_DIRECTORIES=1"
call :CHECK_EMPTY_DIRECTORY "%DATA_DIR%"
if errorlevel 1 set "LEFTOVER_DIRECTORIES=1"
if "%LEFTOVER_DIRECTORIES%"=="0" goto :CONFIGURE
if "%LOCAL_MACHINE_INSTALL%"=="1" goto :LOCAL_MACHINE_LEFTOVERS

call :UI install.leftovers "%SERVICE_NAME%"
if exist "%INSTALL_ROOT%\" call :UI install.application_path "%INSTALL_ROOT%"
if exist "%DATA_DIR%\" call :UI install.data_path "%DATA_DIR%"
call :UI install.leftovers_warning
call :CHOICE 12
if errorlevel 2 goto :CANCELLED
call :DELETE_DIRECTORY_RETRY "%INSTALL_ROOT%"
if errorlevel 1 goto :INSTALL_LEFTOVER_DELETE_FAILED
call :DELETE_DIRECTORY_RETRY "%DATA_DIR%"
if errorlevel 1 goto :DATA_LEFTOVER_DELETE_FAILED

:CONFIGURE
if "%LOCAL_MACHINE_INSTALL%"=="1" goto :CONFIGURE_LOCAL_MACHINE
if "%REINSTALL%"=="1" goto :CONFIGURE_WITH_IMPORT
"%HELPER%" configure-interactive --template "%SETTINGS_TEMPLATE%" --output "%CONFIG_TEMP%" --language "%UI_LANGUAGE%"
if errorlevel 1 goto :HELPER_FAILED
goto :CONFIGURED

:CONFIGURE_LOCAL_MACHINE
"%HELPER%" configure-local-machine --template "%SETTINGS_TEMPLATE%" --output "%CONFIG_TEMP%" --authentication-mode "%LOCAL_AUTH_MODE%" --language "%UI_LANGUAGE%"
if errorlevel 1 goto :HELPER_FAILED
goto :CONFIGURED

:CONFIGURE_WITH_IMPORT
if not exist "%DATA_DIR%\Settings.json" goto :CONFIGURE_WITHOUT_OLD_SETTINGS
"%HELPER%" configure-interactive --template "%SETTINGS_TEMPLATE%" --import-settings "%DATA_DIR%\Settings.json" --output "%CONFIG_TEMP%" --language "%UI_LANGUAGE%"
if errorlevel 1 goto :HELPER_FAILED
goto :CONFIGURED

:CONFIGURE_WITHOUT_OLD_SETTINGS
"%HELPER%" configure-interactive --template "%SETTINGS_TEMPLATE%" --output "%CONFIG_TEMP%" --language "%UI_LANGUAGE%"
if errorlevel 1 goto :HELPER_FAILED

:CONFIGURED
"%HELPER%" inspect --settings "%CONFIG_TEMP%" > "%HELPER_OUTPUT%"
if errorlevel 1 goto :HELPER_FAILED
for /f "usebackq tokens=1,* delims==" %%A in ("%HELPER_OUTPUT%") do set "CFG_%%A=%%B"
del /Q "%HELPER_OUTPUT%" >nul 2>&1
if not defined CFG_port goto :HELPER_FAILED
if not defined CFG_year goto :HELPER_FAILED
if not defined CFG_threads goto :HELPER_FAILED
if not defined CFG_file_timeout_sec goto :HELPER_FAILED
if not defined CFG_prm_short_content_autodetect goto :HELPER_FAILED
if not defined CFG_document_catalog_storage goto :HELPER_FAILED
set "SERVICE_PORT=%CFG_port%"
set "SERVICE_YEAR=%CFG_year%"
set "SERVICE_THREADS=%CFG_threads%"
set "FILE_TIMEOUT=%CFG_file_timeout_sec%"
set "PRM_AUTODETECT=%CFG_prm_short_content_autodetect%"
set "DOCUMENT_CATALOG_STORAGE=%CFG_document_catalog_storage%"
if not defined CFG_authentication_mode set "CFG_authentication_mode=required"
call :UI install.authentication_mode "%CFG_authentication_mode%"
"%HELPER%" validate --settings "%CONFIG_TEMP%" >nul
if errorlevel 1 goto :HELPER_FAILED

> "%ENDPOINT_TEMP%" echo server_id=%SERVICE_INSTANCE%
>> "%ENDPOINT_TEMP%" echo display_name=%DISPLAY_NAME%
>> "%ENDPOINT_TEMP%" echo host=%COMPUTERNAME%
>> "%ENDPOINT_TEMP%" echo god=%SERVICE_YEAR%
>> "%ENDPOINT_TEMP%" echo port=%SERVICE_PORT%
>> "%ENDPOINT_TEMP%" echo service_name=%SERVICE_NAME%
if not exist "%ENDPOINT_TEMP%" goto :HELPER_FAILED

:DIRECTORIES_VALID
call :UI install.config_header
call :UI install.config_port "%SERVICE_PORT%"
call :UI install.config_year "%SERVICE_YEAR%"
call :UI install.config_threads "%SERVICE_THREADS%"
call :UI install.config_timeout "%FILE_TIMEOUT%"
if "%PRM_AUTODETECT%"=="1" call :UI install.config_prm_on
if "%PRM_AUTODETECT%"=="0" call :UI install.config_prm_off
call :UI install.config_catalog "%DOCUMENT_CATALOG_STORAGE%"

if "%REINSTALL%"=="0" goto :CHECK_NEW_PORT
call :UI install.step_stop
call :STOP_SERVICE
if errorlevel 1 goto :FAILED

if "%BACKUP_MODE%"=="none" goto :CHECK_NEW_PORT
call :UI install.step_export
"%HELPER%" backup --install-root "%INSTALL_ROOT%" --data-dir "%DATA_DIR%" --destination "%BACKUP_DESTINATION%" --mode %BACKUP_MODE%
if errorlevel 1 goto :RESTART_OLD_SERVICE_AND_FAIL

:CHECK_NEW_PORT
"%HELPER%" check-port --port %SERVICE_PORT% >nul
if errorlevel 1 goto :PORT_IN_USE
if "%REINSTALL%"=="0" goto :COPY_APPLICATION

call :UI install.preparing_rollback
set "ROLLBACK_INSTALL=%INSTALL_ROOT%.rollback-%RANDOM%-%RANDOM%"
set "ROLLBACK_RUNTIME=%DATA_DIR%.runtime-update-%RANDOM%-%RANDOM%"
if exist "%ROLLBACK_INSTALL%" goto :ROLLBACK_PREPARE_FAILED
if exist "%ROLLBACK_RUNTIME%" goto :ROLLBACK_PREPARE_FAILED
if exist "%INSTALL_ROOT%" move "%INSTALL_ROOT%" "%ROLLBACK_INSTALL%" >nul
if exist "%INSTALL_ROOT%" goto :ROLLBACK_PREPARE_FAILED
set "APP_ROLLBACK_READY=1"

:COPY_APPLICATION
call :UI install.step_copy
md "%INSTALLED_BIN%" >nul 2>&1
md "%INSTALLED_TOOLS%" >nul 2>&1
if not exist "%INSTALLED_BIN%\" goto :COPY_FAILED
if not exist "%INSTALLED_TOOLS%\" goto :COPY_FAILED
xcopy.exe "%PACKAGE_ROOT%app\*" "%INSTALLED_BIN%\" /E /I /H /R /Y >nul
if errorlevel 1 goto :COPY_FAILED
xcopy.exe "%PACKAGE_ROOT%tools\*" "%INSTALLED_TOOLS%\" /E /I /H /R /Y >nul
if errorlevel 1 goto :COPY_FAILED
copy /Y "%PACKAGE_ROOT%README.txt" "%INSTALL_ROOT%\README.txt" >nul
if errorlevel 1 goto :COPY_FAILED
copy /Y "%PACKAGE_ROOT%INSTALLATION_GUIDE_RU.txt" "%INSTALL_ROOT%\INSTALLATION_GUIDE_RU.txt" >nul
if errorlevel 1 goto :COPY_FAILED
> "%INSTALL_ROOT%\ServiceInstance.cmd" echo @rem Installed instance id; portable management scripts use the installed-service picker.
>> "%INSTALL_ROOT%\ServiceInstance.cmd" echo set "SERVICE_INSTANCE=%SERVICE_INSTANCE%"
if errorlevel 1 goto :COPY_FAILED

set "GET_ATTACHMENTS_USED=0"
if "%LOCAL_MACHINE_INSTALL%"=="1" goto :AFTER_ATTACHMENTS_CHOICE
call :UI install.attachments_menu
call :CHOICE 12
if errorlevel 2 goto :AFTER_ATTACHMENTS_CHOICE
if errorlevel 1 set "GET_ATTACHMENTS_USED=1"
:AFTER_ATTACHMENTS_CHOICE
if "%REINSTALL%"=="1" goto :UPDATE_DATA

:FRESH_DATA
call :UI install.step_fresh_data
md "%DATA_DIR%" >nul 2>&1
md "%DATA_DIR%\logs" >nul 2>&1
if not exist "%DATA_DIR%\" goto :COPY_FAILED
xcopy.exe "%PACKAGE_ROOT%data\*" "%DATA_DIR%\" /E /I /H /R /Y >nul
if errorlevel 1 goto :COPY_FAILED
copy /Y "%CONFIG_TEMP%" "%DATA_DIR%\Settings.json" >nul
if errorlevel 1 goto :COPY_FAILED
copy /Y "%ENDPOINT_TEMP%" "%DATA_DIR%\client-endpoint.txt" >nul
if errorlevel 1 goto :COPY_FAILED
if "%GET_ATTACHMENTS_USED%"=="1" goto :FRESH_PREFIX_MAP_YES
if exist "%DATA_DIR%\prefix_map.json" del /F /Q "%DATA_DIR%\prefix_map.json" >nul 2>&1
goto :REGISTER_SERVICE

:FRESH_PREFIX_MAP_YES
if not exist "%PACKAGE_ROOT%data\prefix_map.json" goto :FRESH_PREFIX_MAP_MISSING
"%HELPER%" validate-prefix-map --path "%PACKAGE_ROOT%data\prefix_map.json"
if errorlevel 1 goto :FRESH_PREFIX_MAP_INVALID
copy /Y "%PACKAGE_ROOT%data\prefix_map.json" "%DATA_DIR%\prefix_map.json" >nul
if errorlevel 1 goto :COPY_FAILED
goto :REGISTER_SERVICE

:FRESH_PREFIX_MAP_MISSING
set "PREFIX_MAP_WARN_ID=install.prefix_package_missing"
call :OFFER_PREFIX_MAP_CONTINUE
if errorlevel 1 goto :ROLLBACK_OR_FAIL
goto :REGISTER_SERVICE

:FRESH_PREFIX_MAP_INVALID
set "PREFIX_MAP_WARN_ID=install.prefix_package_invalid"
call :OFFER_PREFIX_MAP_CONTINUE
if errorlevel 1 goto :ROLLBACK_OR_FAIL
goto :REGISTER_SERVICE

:UPDATE_DATA
call :UI install.step_update_data
"%HELPER%" runtime-update-apply --data-dir "%DATA_DIR%" --package-data "%PACKAGE_ROOT%data" --generated-settings "%CONFIG_TEMP%" --generated-endpoint "%ENDPOINT_TEMP%" --rollback-dir "%ROLLBACK_RUNTIME%"
if errorlevel 2 goto :RUNTIME_APPLY_FAILED_BEFORE_MUTATION
if errorlevel 1 goto :RUNTIME_APPLY_FAILED
set "RUNTIME_TX_READY=1"
set "RUNTIME_TX_APPLIED=1"
if "%GET_ATTACHMENTS_USED%"=="1" goto :UPDATE_PREFIX_MAP
goto :REGISTER_SERVICE

:UPDATE_PREFIX_MAP
if not exist "%DATA_DIR%\prefix_map.json" goto :UPDATE_PREFIX_MAP_MISSING
"%HELPER%" validate-prefix-map --path "%DATA_DIR%\prefix_map.json"
if errorlevel 1 goto :UPDATE_PREFIX_MAP_INVALID
goto :REGISTER_SERVICE

:UPDATE_PREFIX_MAP_MISSING
set "PREFIX_MAP_WARN_ID=install.prefix_instance_missing"
call :OFFER_PREFIX_MAP_CONTINUE
if errorlevel 1 goto :ROLLBACK_OR_FAIL
goto :REGISTER_SERVICE

:UPDATE_PREFIX_MAP_INVALID
set "PREFIX_MAP_WARN_ID=install.prefix_instance_invalid"
call :OFFER_PREFIX_MAP_CONTINUE
if errorlevel 1 goto :ROLLBACK_OR_FAIL
goto :REGISTER_SERVICE

:REGISTER_SERVICE
call :UI install.step_register
call :UI install.localsystem
if "%REINSTALL%"=="1" goto :CONFIG_EXISTING_SERVICE
set "SERVICE_SETUP_COMMAND=sc.exe create"
sc.exe create "%SERVICE_NAME%" binPath= "\"%INSTALLED_BIN%\SearchEngine.exe\" --service --service-name \"%SERVICE_NAME%\" --data-dir \"%DATA_DIR%\"" start= delayed-auto DisplayName= "%DISPLAY_NAME%" > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED
goto :CONFIGURE_SERVICE_COMMON

:CONFIG_EXISTING_SERVICE
set "SERVICE_SETUP_COMMAND=sc.exe config"
sc.exe config "%SERVICE_NAME%" binPath= "\"%INSTALLED_BIN%\SearchEngine.exe\" --service --service-name \"%SERVICE_NAME%\" --data-dir \"%DATA_DIR%\"" start= delayed-auto DisplayName= "%DISPLAY_NAME%" > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED

:CONFIGURE_SERVICE_COMMON
set "SERVICE_SETUP_COMMAND=sc.exe description"
sc.exe description "%SERVICE_NAME%" "ASIO search and indexing server; instance=%SERVICE_INSTANCE%" > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED
set "SERVICE_SETUP_COMMAND=sc.exe failure"
sc.exe failure "%SERVICE_NAME%" reset= 86400 actions= restart/60000/restart/60000/restart/300000 > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED
set "SERVICE_SETUP_COMMAND=sc.exe failureflag"
sc.exe failureflag "%SERVICE_NAME%" 1 > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED
set "SERVICE_SETUP_COMMAND=reg.exe add PreshutdownTimeout"
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\%SERVICE_NAME%" /v PreshutdownTimeout /t REG_DWORD /d 180000 /f > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED

call :UI install.step_firewall "%SERVICE_PORT%"
netsh.exe advfirewall firewall delete rule name="%FIREWALL_RULE%" >nul 2>&1
set "SERVICE_SETUP_COMMAND=netsh.exe advfirewall firewall add rule"
netsh.exe advfirewall firewall add rule name="%FIREWALL_RULE%" dir=in action=allow protocol=TCP localport=%SERVICE_PORT% program="%INSTALLED_BIN%\SearchEngine.exe" enable=yes > "%HELPER_OUTPUT%" 2>&1
if errorlevel 1 goto :SERVICE_SETUP_FAILED

:LOCAL_MACHINE_POST_SETUP
if not "%LOCAL_MACHINE_INSTALL%"=="1" goto :START_SERVICE
if /I "%CFG_authentication_mode%"=="none" goto :LOCAL_MACHINE_INITIAL_UPDATE
call :UI install.local_auth
call :PROVISION_LOCAL_MACHINE_AUTH
if errorlevel 1 goto :LOCAL_MACHINE_AUTH_FAILED
:LOCAL_MACHINE_INITIAL_UPDATE
call :UI install.local_initial_update
call :RUN_LOCAL_INITIAL_UPDATE
set "LOCAL_INITIAL_UPDATE_EXIT=%ERRORLEVEL%"

:START_SERVICE
call :UI install.step_start
sc.exe start "%SERVICE_NAME%" >nul
if errorlevel 1 goto :SERVICE_START_FAILED
call :WAIT_FOR_RUNNING
if errorlevel 1 goto :SERVICE_START_FAILED
call :WAIT_FOR_HEALTH_PORT %SERVICE_PORT%
if errorlevel 1 goto :SERVICE_HEALTH_FAILED

if "%APP_ROLLBACK_READY%"=="0" goto :COMMIT_RUNTIME
rmdir /S /Q "%ROLLBACK_INSTALL%" >nul 2>&1
if exist "%ROLLBACK_INSTALL%" call :UI install.old_app_warning "%ROLLBACK_INSTALL%"
set "APP_ROLLBACK_READY=0"

:COMMIT_RUNTIME
if "%RUNTIME_TX_APPLIED%"=="0" goto :INSTALLED
"%HELPER%" runtime-update-commit --data-dir "%DATA_DIR%" --rollback-dir "%ROLLBACK_RUNTIME%"
if errorlevel 1 call :UI install.runtime_tx_warning "%ROLLBACK_RUNTIME%"
set "RUNTIME_TX_READY=0"
set "RUNTIME_TX_APPLIED=0"

:INSTALLED
del /Q "%CONFIG_TEMP%" >nul 2>&1
del /Q "%ENDPOINT_TEMP%" >nul 2>&1
del /Q "%HELPER_OUTPUT%" >nul 2>&1
call :UI install.success "%SERVICE_NAME%" "%INSTALL_ROOT%" "%DATA_DIR%" "%SERVICE_YEAR%" "%SERVICE_PORT%" "%COMPUTERNAME%"
if "%LOCAL_MACHINE_INSTALL%"=="1" if "%LOCAL_INITIAL_UPDATE_EXIT%"=="0" if /I not "%CFG_authentication_mode%"=="none" call :UI install.local_success "%TOKEN_PATH%"
if "%LOCAL_MACHINE_INSTALL%"=="1" if "%LOCAL_INITIAL_UPDATE_EXIT%"=="0" if /I "%CFG_authentication_mode%"=="none" call :UI install.local_success_no_auth
if not "%LOCAL_INITIAL_UPDATE_EXIT%"=="0" goto :LOCAL_INITIAL_UPDATE_FAILED_AFTER_INSTALL
call :PAUSE_UI
exit /b 0

:LOCAL_INITIAL_UPDATE_FAILED_AFTER_INSTALL
call :UI install.local_initial_update_failed "%LOCAL_INITIAL_UPDATE_EXIT%" "%DATA_DIR%" "%INSTALLED_BIN%"
exit /b 20

:VALIDATED
call :UI install.validated
exit /b 0

:CHOOSE_BACKUP
call :UI install.backup_menu
call :CHOICE 123
if errorlevel 3 goto :CONFIRM_NO_BACKUP
if errorlevel 2 set "BACKUP_MODE=settings-logs"
if errorlevel 2 goto :READ_BACKUP_DESTINATION
set "BACKUP_MODE=full"
:READ_BACKUP_DESTINATION
set "BACKUP_DESTINATION="
call :UI common.backup_destination
set /p "BACKUP_DESTINATION="
if "%BACKUP_DESTINATION%"=="" goto :READ_BACKUP_DESTINATION
exit /b 0
:CONFIRM_NO_BACKUP
call :UI install.no_export
call :CHOICE 12
if errorlevel 2 set "BACKUP_MODE=none"
if errorlevel 2 exit /b 0
exit /b 1

:OFFER_PREFIX_MAP_CONTINUE
call :UI install.prefix_warning "%DATA_DIR%\prefix_map.json"
call :UI "%PREFIX_MAP_WARN_ID%"
call :UI install.continue_cancel
call :CHOICE 12
if errorlevel 2 exit /b 1
exit /b 0

:ENSURE_VC_RUNTIME
echo([1/8] Ensuring Microsoft Visual C++ Runtime...
if "%SKIP_VC_REDIST%"=="1" goto :ENSURE_VC_SKIP_FLAG
call :PROBE_SYSTEM_VC_FILES
if errorlevel 1 goto :ENSURE_VC_INSTALL
call :PROBE_VC_RUNTIME
if not errorlevel 1 goto :ENSURE_VC_PRESENT
goto :ENSURE_VC_INSTALL

:ENSURE_VC_PRESENT
echo(Visual C++ Runtime files were found on this computer.
set "CRT_READY=1"
exit /b 0

:ENSURE_VC_SKIP_FLAG
call :PROBE_VC_RUNTIME
if errorlevel 1 goto :ENSURE_VC_SKIP_MISSING
echo(Skipping Visual C++ Runtime setup because /SkipVcRedist was specified.
set "CRT_READY=1"
exit /b 0

:ENSURE_VC_SKIP_MISSING
echo(ERROR: /SkipVcRedist was specified, but Visual C++ Runtime was not detected.
echo(Install the packaged redistributable or rerun without /SkipVcRedist.
exit /b 1

:ENSURE_VC_INSTALL
echo(Visual C++ Runtime files were not detected in the Windows system directory.
echo(Installing Microsoft Visual C++ Runtime...
start "" /wait "%VC_REDIST%" /install /quiet /norestart
set "REDIST_EXIT=%ERRORLEVEL%"
goto :ENSURE_VC_AFTER_INSTALL

:ENSURE_VC_AFTER_INSTALL
call :PROBE_VC_RUNTIME
if not errorlevel 1 goto :ENSURE_VC_INSTALLED_OK
if "%REDIST_EXIT%"=="3010" goto :ENSURE_VC_REBOOT_REQUIRED
echo(ERROR: Visual C++ Runtime files are still missing after setup.
echo(SearchEngineConfig.exe cannot start. Install Windows 7 SP1, KB2999226 and
echo(KB3033929, then rerun this installer.
exit /b 1

:ENSURE_VC_INSTALLED_OK
set "CRT_READY=1"
if "%REDIST_EXIT%"=="0" exit /b 0
if "%REDIST_EXIT%"=="1638" exit /b 0
if "%REDIST_EXIT%"=="3010" echo(WARNING: A Windows restart is recommended. Continuing with the packaged runtime files beside the program.
if not "%REDIST_EXIT%"=="3010" echo(WARNING: Visual C++ Runtime setup failed with exit code %REDIST_EXIT%. Continuing with the packaged runtime files beside the program.
exit /b 0

:ENSURE_VC_REBOOT_REQUIRED
echo(ERROR: Visual C++ Runtime requires a Windows restart before SearchEngineConfig.exe can start.
echo(Restart the computer and run this installer again.
exit /b 1

:PROBE_SYSTEM_VC_FILES
if /I "%TARGET_ARCH%"=="x64" goto :PROBE_SYSTEM_VC_X64
set "CRT_DIR=%SystemRoot%\System32"
if not "%ProgramFiles(x86)%"=="" set "CRT_DIR=%SystemRoot%\SysWOW64"
goto :PROBE_SYSTEM_VC_CHECK

:PROBE_SYSTEM_VC_X64
set "CRT_DIR=%SystemRoot%\System32"
if exist "%SystemRoot%\Sysnative\" set "CRT_DIR=%SystemRoot%\Sysnative"

:PROBE_SYSTEM_VC_CHECK
if not exist "%CRT_DIR%\vcruntime140.dll" exit /b 1
if not exist "%CRT_DIR%\msvcp140.dll" exit /b 1
REM vcruntime140_1.dll exists only in x64 CRT folders.
if /I "%TARGET_ARCH%"=="x64" if not exist "%CRT_DIR%\vcruntime140_1.dll" exit /b 1
exit /b 0

:PROBE_VC_RUNTIME
REM Prefer CRT DLLs beside the helper so a failed vc_redist.exe still lets
REM the quick local installers start. Do not launch the helper until those files
REM exist somewhere, or Windows shows a blocking missing-DLL dialog.
for %%I in ("%HELPER%") do set "HELPER_DIR=%%~dpI"
if not exist "%HELPER_DIR%vcruntime140.dll" goto :PROBE_VC_SYSTEM
if not exist "%HELPER_DIR%msvcp140.dll" goto :PROBE_VC_SYSTEM
if /I "%TARGET_ARCH%"=="x64" if not exist "%HELPER_DIR%vcruntime140_1.dll" goto :PROBE_VC_SYSTEM
goto :PROBE_VC_HELPER_LOAD

:PROBE_VC_SYSTEM
call :PROBE_SYSTEM_VC_FILES
if errorlevel 1 exit /b 1

:PROBE_VC_HELPER_LOAD
"%HELPER%" system-info >nul 2>&1
if errorlevel 1 exit /b 1
exit /b 0

:STOP_SERVICE
set "STOPPED_SERVICE_PID="
for /f "tokens=2 delims=:" %%P in ('sc.exe queryex "%SERVICE_NAME%" ^| findstr.exe /R /C:":[ ]*[1-9][0-9]*[ ]*$"') do set "STOPPED_SERVICE_PID=%%P"
set "STOPPED_SERVICE_PID=%STOPPED_SERVICE_PID: =%"
echo(%STOPPED_SERVICE_PID%| findstr.exe /R /X "[1-9][0-9]*" >nul
if errorlevel 1 set "STOPPED_SERVICE_PID="
sc.exe stop "%SERVICE_NAME%" >nul 2>&1
set /a WAIT_SECONDS=0
:WAIT_STOPPED_LOOP
sc.exe query "%SERVICE_NAME%" | findstr.exe /R /C:"[ ]1[ ]*STOPPED" >nul
if not errorlevel 1 goto :WAIT_STOPPED_PROCESS_EXIT
set /a WAIT_SECONDS+=1
if %WAIT_SECONDS% GEQ 120 goto :OFFER_FORCE_STOP
ping.exe 127.0.0.1 -n 2 >nul
goto :WAIT_STOPPED_LOOP
:OFFER_FORCE_STOP
if "%LOCAL_MACHINE_INSTALL%"=="1" exit /b 1
call :UI common.stop_timeout
call :CHOICE 12
if errorlevel 2 exit /b 1
set "SERVICE_PID="
for /f "tokens=2 delims=:" %%P in ('sc.exe queryex "%SERVICE_NAME%" ^| findstr.exe /R /C:":[ ]*[1-9][0-9]*[ ]*$"') do set "SERVICE_PID=%%P"
set "SERVICE_PID=%SERVICE_PID: =%"
echo(%SERVICE_PID%| findstr.exe /R /X "[1-9][0-9]*" >nul
if errorlevel 1 exit /b 1
taskkill.exe /PID %SERVICE_PID% /T /F >nul 2>&1
if errorlevel 1 exit /b 1
ping.exe 127.0.0.1 -n 3 >nul
sc.exe query "%SERVICE_NAME%" | findstr.exe /R /C:"[ ]1[ ]*STOPPED" >nul
if errorlevel 1 exit /b 1
exit /b 0

:WAIT_STOPPED_PROCESS_EXIT
if not defined STOPPED_SERVICE_PID exit /b 0
set /a PROCESS_WAIT_SECONDS=0
:WAIT_STOPPED_PROCESS_LOOP
tasklist.exe /FI "PID eq %STOPPED_SERVICE_PID%" /NH 2>nul | findstr.exe /R /C:"[ ]%STOPPED_SERVICE_PID%[ ]" >nul
if errorlevel 1 exit /b 0
set /a PROCESS_WAIT_SECONDS+=1
if %PROCESS_WAIT_SECONDS% GEQ 30 goto :OFFER_FORCE_STOPPED_PROCESS
ping.exe 127.0.0.1 -n 2 >nul
goto :WAIT_STOPPED_PROCESS_LOOP

:OFFER_FORCE_STOPPED_PROCESS
if "%LOCAL_MACHINE_INSTALL%"=="1" exit /b 1
call :UI common.stopped_process "%STOPPED_SERVICE_PID%"
call :CHOICE 12
if errorlevel 2 exit /b 1
taskkill.exe /PID %STOPPED_SERVICE_PID% /T /F >nul 2>&1
if errorlevel 1 exit /b 1
ping.exe 127.0.0.1 -n 3 >nul
exit /b 0

:WAIT_FOR_RUNNING
set /a WAIT_SECONDS=0
:WAIT_RUNNING_LOOP
sc.exe query "%SERVICE_NAME%" | findstr.exe /R /C:"[ ]4[ ]*RUNNING" >nul
if not errorlevel 1 exit /b 0
set /a WAIT_SECONDS+=1
if %WAIT_SECONDS% GEQ 120 exit /b 1
ping.exe 127.0.0.1 -n 2 >nul
goto :WAIT_RUNNING_LOOP

:WAIT_FOR_HEALTH_PORT
set "HEALTH_PORT=%~1"
if "%HEALTH_PORT%"=="" exit /b 1
set /a HEALTH_ATTEMPTS=0
:HEALTH_PORT_LOOP
"%HELPER%" health --port %HEALTH_PORT% --timeout-ms 10000 >nul 2>&1
if not errorlevel 1 exit /b 0
set /a HEALTH_ATTEMPTS+=1
if %HEALTH_ATTEMPTS% GEQ 12 exit /b 1
ping.exe 127.0.0.1 -n 3 >nul
goto :HEALTH_PORT_LOOP

:CHECK_EMPTY_DIRECTORY
if not exist "%~1\" exit /b 0
dir /b /a "%~1" 2>nul | findstr.exe "." >nul
if errorlevel 1 exit /b 0
exit /b 1

:PROVISION_LOCAL_MACHINE_AUTH
set "TOKEN_AUTH_LOG=%TEMP%\%SERVICE_NAME%-LocalAuth-%RANDOM%-%RANDOM%.log"
set "TOKEN_KEYSTORE_EXISTED=0"
if not defined LOCALAPPDATA (
    call :UI install.local_auth_profile_missing
    exit /b 1
)
set "TOKEN_PATH=%LOCALAPPDATA%\SearchEngine\searchclient-auth-token.json"
set "TOKEN_KEYSTORE=%ProgramData%\SearchClientTokenIssuer\keys"
if exist "%TOKEN_KEYSTORE%\private.enc.pem" set "TOKEN_KEYSTORE_EXISTED=1"
if exist "%TOKEN_KEYSTORE%\public.pem" set "TOKEN_KEYSTORE_EXISTED=1"
md "%LOCALAPPDATA%\SearchEngine" >nul 2>&1
if not exist "%LOCALAPPDATA%\SearchEngine\" (
    call :UI install.local_auth_token_dir_failed "%LOCALAPPDATA%\SearchEngine"
    exit /b 1
)

"%INSTALLED_TOOLS%\SearchClientTokenIssuer.exe" --language "%UI_LANGUAGE%" --show-computer-id >"%TOKEN_AUTH_LOG%.uuid" 2>"%TOKEN_AUTH_LOG%"
set "TOKEN_COMMAND_EXIT=%ERRORLEVEL%"
if not "%TOKEN_COMMAND_EXIT%"=="0" (
    call :UI install.local_auth_uuid_failed "%TOKEN_COMMAND_EXIT%"
    call :UI install.local_auth_diagnostic "%TOKEN_AUTH_LOG%"
    exit /b 1
)

set "TOKEN_ISSUER_PASSWORD=12345678"
set "LOCAL_COMPUTER_UUID="
set /p LOCAL_COMPUTER_UUID=<"%TOKEN_AUTH_LOG%.uuid"
del /Q "%TOKEN_AUTH_LOG%.uuid" >nul 2>&1
if not defined LOCAL_COMPUTER_UUID exit /b 1
"%INSTALLED_TOOLS%\SearchClientTokenIssuer.exe" --language "%UI_LANGUAGE%" --device-type computer --name operator --id "PC-%LOCAL_COMPUTER_UUID%" --output "%TOKEN_PATH%" --defaults "%INSTALLED_TOOLS%\searchclient-auth-token.defaults.json" --keystore "%TOKEN_KEYSTORE%" --password-env TOKEN_ISSUER_PASSWORD --yes >nul 2>"%TOKEN_AUTH_LOG%"
set "TOKEN_COMMAND_EXIT=%ERRORLEVEL%"
if not "%TOKEN_COMMAND_EXIT%"=="0" (
    call :UI install.local_auth_issue_failed "%TOKEN_COMMAND_EXIT%"
    if "%TOKEN_KEYSTORE_EXISTED%"=="1" call :UI install.local_auth_existing_keystore "%TOKEN_KEYSTORE%"
    call :UI install.local_auth_diagnostic "%TOKEN_AUTH_LOG%"
    goto :PROVISION_LOCAL_MACHINE_AUTH_DONE
)
"%INSTALLED_TOOLS%\SearchClientTokenIssuer.exe" --language "%UI_LANGUAGE%" --keystore "%TOKEN_KEYSTORE%" --export-public "%DATA_DIR%" >nul 2>"%TOKEN_AUTH_LOG%"
set "TOKEN_COMMAND_EXIT=%ERRORLEVEL%"
if not "%TOKEN_COMMAND_EXIT%"=="0" (
    call :UI install.local_auth_export_failed "%TOKEN_COMMAND_EXIT%"
    call :UI install.local_auth_diagnostic "%TOKEN_AUTH_LOG%"
    goto :PROVISION_LOCAL_MACHINE_AUTH_DONE
)
"%INSTALLED_TOOLS%\AuthDbTool.exe" --db "%DATA_DIR%\auth_clients.sqlite" add-from-token --token "%TOKEN_PATH%" >nul 2>"%TOKEN_AUTH_LOG%"
set "TOKEN_COMMAND_EXIT=%ERRORLEVEL%"
if not "%TOKEN_COMMAND_EXIT%"=="0" (
    call :UI install.local_auth_register_failed "%TOKEN_COMMAND_EXIT%"
    call :UI install.local_auth_diagnostic "%TOKEN_AUTH_LOG%"
)
:PROVISION_LOCAL_MACHINE_AUTH_DONE
set "TOKEN_ISSUER_PASSWORD="
if not "%TOKEN_COMMAND_EXIT%"=="0" exit /b 1
del /Q "%TOKEN_AUTH_LOG%" >nul 2>&1
exit /b 0

:RUN_LOCAL_INITIAL_UPDATE
"%INSTALLED_BIN%\SearchEngine.exe" --initial-update --data-dir "%DATA_DIR%"
exit /b %ERRORLEVEL%

:DELETE_DIRECTORY_RETRY
set "DELETE_TARGET=%~1"
if not exist "%DELETE_TARGET%\" exit /b 0
attrib.exe -R -S -H "%DELETE_TARGET%\*" /S /D >nul 2>&1
set /a DELETE_ATTEMPT=0
:DELETE_DIRECTORY_LOOP
rmdir /S /Q "%DELETE_TARGET%" >nul 2>&1
if not exist "%DELETE_TARGET%\" exit /b 0
set /a DELETE_ATTEMPT+=1
if %DELETE_ATTEMPT% GEQ 30 goto :OFFER_DIRECTORY_DELETE_RETRY
ping.exe 127.0.0.1 -n 2 >nul
goto :DELETE_DIRECTORY_LOOP

:OFFER_DIRECTORY_DELETE_RETRY
if "%LOCAL_MACHINE_INSTALL%"=="1" exit /b 1
call :UI common.directory_retry "%DELETE_TARGET%"
call :CHOICE 12
if errorlevel 2 exit /b 1
set /a DELETE_ATTEMPT=0
attrib.exe -R -S -H "%DELETE_TARGET%\*" /S /D >nul 2>&1
goto :DELETE_DIRECTORY_LOOP

:RESTART_OLD_SERVICE_AND_FAIL
sc.exe start "%SERVICE_NAME%" >nul 2>&1
goto :FAILED

:ROLLBACK_PREPARE_FAILED
call :UI install.rollback_prepare_failed
if exist "%ROLLBACK_INSTALL%" if not exist "%INSTALL_ROOT%" move "%ROLLBACK_INSTALL%" "%INSTALL_ROOT%" >nul
sc.exe start "%SERVICE_NAME%" >nul 2>&1
goto :FAILED

:PORT_IN_USE
call :UI install.port_in_use "%SERVICE_PORT%"
if "%REINSTALL%"=="0" goto :ROLLBACK_OR_FAIL
if "%APP_ROLLBACK_READY%"=="1" goto :ROLLBACK_OR_FAIL
goto :RESTART_OLD_SERVICE_AND_FAIL

:COPY_FAILED
call :UI install.copy_failed
goto :ROLLBACK_OR_FAIL

:SERVICE_SETUP_FAILED
REM Preserve the failing exit code before localized UI or rollback changes it.
set "SERVICE_SETUP_EXIT=%ERRORLEVEL%"
call :UI install.service_setup_failed
echo [%SERVICE_SETUP_COMMAND%] ERRORLEVEL=%SERVICE_SETUP_EXIT%
if exist "%HELPER_OUTPUT%" type "%HELPER_OUTPUT%"
goto :ROLLBACK_OR_FAIL

:SERVICE_START_FAILED
call :UI install.service_start_failed
sc.exe query "%SERVICE_NAME%"
goto :ROLLBACK_OR_FAIL

:SERVICE_HEALTH_FAILED
call :UI install.health_failed "%DATA_DIR%"
goto :ROLLBACK_OR_FAIL

:LOCAL_MACHINE_AUTH_FAILED
call :UI install.local_auth_failed
goto :ROLLBACK_OR_FAIL

:ROLLBACK_OR_FAIL
if "%APP_ROLLBACK_READY%"=="1" goto :ROLLBACK_REINSTALL
if "%RUNTIME_TX_READY%"=="1" goto :ROLLBACK_REINSTALL
if "%RUNTIME_TX_APPLIED%"=="1" goto :ROLLBACK_REINSTALL
sc.exe query "%SERVICE_NAME%" >nul 2>&1
if errorlevel 1 goto :CLEAN_FAILURE_FIREWALL
call :STOP_SERVICE
sc.exe delete "%SERVICE_NAME%" >nul 2>&1
:CLEAN_FAILURE_FIREWALL
netsh.exe advfirewall firewall delete rule name="%FIREWALL_RULE%" >nul 2>&1
if "%LOCAL_MACHINE_INSTALL%"=="1" goto :CLEAN_LOCAL_MACHINE_FAILURE
goto :FAILED_WITH_FILES

:CLEAN_LOCAL_MACHINE_FAILURE
call :DELETE_DIRECTORY_RETRY "%INSTALL_ROOT%"
call :DELETE_DIRECTORY_RETRY "%DATA_DIR%"
if exist "%INSTALL_ROOT%\" goto :FAILED_WITH_FILES
if exist "%DATA_DIR%\" goto :FAILED_WITH_FILES
goto :FAILED

:RUNTIME_APPLY_FAILED_BEFORE_MUTATION
rem Exit 2: helper never started managed mutation. Restore the old application
rem and service even if a diagnostic TX directory remains.
set "RUNTIME_APPLY_BEFORE_MUTATION=1"
if exist "%ROLLBACK_RUNTIME%\" set "RUNTIME_TX_READY=1"
goto :ROLLBACK_OR_FAIL

:RUNTIME_APPLY_FAILED
rem Exit 1: mutation may have started. Helper rollback is required.
if not exist "%ROLLBACK_RUNTIME%\" goto :ROLLBACK_OR_FAIL
set "RUNTIME_TX_READY=1"
set "RUNTIME_TX_APPLIED=1"
goto :ROLLBACK_OR_FAIL

:ROLLBACK_REINSTALL
call :UI install.restoring
set "ROLLBACK_APP_OK=0"
set "ROLLBACK_RUNTIME_OK=0"
set "ROLLBACK_HEALTH_OK=0"
call :STOP_SERVICE
if errorlevel 1 goto :ROLLBACK_STOP_FAILED
if "%APP_ROLLBACK_READY%"=="1" goto :ROLLBACK_RESTORE_APP
set "ROLLBACK_APP_OK=1"
goto :ROLLBACK_RUNTIME_FILES

:ROLLBACK_RESTORE_APP
call :DELETE_DIRECTORY_RETRY "%INSTALL_ROOT%"
if errorlevel 1 goto :ROLLBACK_FILES_FAILED
if exist "%INSTALL_ROOT%" goto :ROLLBACK_FILES_FAILED
move "%ROLLBACK_INSTALL%" "%INSTALL_ROOT%" >nul
if not exist "%INSTALL_ROOT%" goto :ROLLBACK_FILES_FAILED
set "APP_ROLLBACK_READY=0"
set "ROLLBACK_APP_OK=1"

:ROLLBACK_RUNTIME_FILES
if "%RUNTIME_APPLY_BEFORE_MUTATION%"=="1" goto :ROLLBACK_SKIP_HELPER
if "%RUNTIME_TX_READY%"=="1" goto :ROLLBACK_RUNTIME_DO
if "%RUNTIME_TX_APPLIED%"=="1" goto :ROLLBACK_RUNTIME_DO
set "ROLLBACK_RUNTIME_OK=1"
goto :ROLLBACK_FIREWALL

:ROLLBACK_SKIP_HELPER
rem Mutation never started. Do not consult rollback; Absent leftover TX must
rem not stop restoration of the old service. Prepared TX is committed later.
set "ROLLBACK_RUNTIME_OK=1"
goto :ROLLBACK_FIREWALL

:ROLLBACK_RUNTIME_DO
rem Consult the helper even when the TX directory exists. prepared/restored is a
rem no-op; only mutation_started performs managed restore. A missing directory
rem means there is nothing to consult.
if not exist "%ROLLBACK_RUNTIME%\" goto :ROLLBACK_RUNTIME_ALREADY_CLEARED
"%HELPER%" runtime-update-rollback --data-dir "%DATA_DIR%" --rollback-dir "%ROLLBACK_RUNTIME%"
if errorlevel 1 goto :ROLLBACK_RUNTIME_FAILED
:ROLLBACK_RUNTIME_ALREADY_CLEARED
set "RUNTIME_TX_APPLIED=0"
set "ROLLBACK_RUNTIME_OK=1"

:ROLLBACK_FIREWALL
netsh.exe advfirewall firewall delete rule name="%FIREWALL_RULE%" >nul 2>&1
if defined OLD_port netsh.exe advfirewall firewall add rule name="%FIREWALL_RULE%" dir=in action=allow protocol=TCP localport=%OLD_port% program="%INSTALLED_BIN%\SearchEngine.exe" enable=yes >nul 2>&1
sc.exe start "%SERVICE_NAME%" >nul 2>&1
if not defined OLD_port goto :ROLLBACK_NO_HEALTH
call :WAIT_FOR_RUNNING
if errorlevel 1 goto :ROLLBACK_HEALTH_FAILED
call :WAIT_FOR_HEALTH_PORT %OLD_port%
if errorlevel 1 goto :ROLLBACK_HEALTH_FAILED
set "ROLLBACK_HEALTH_OK=1"
if "%ROLLBACK_APP_OK%"=="0" goto :ROLLBACK_INCOMPLETE
if "%ROLLBACK_RUNTIME_OK%"=="0" goto :ROLLBACK_INCOMPLETE
if not exist "%ROLLBACK_RUNTIME%\" goto :ROLLBACK_OLD_SERVICE_OK
"%HELPER%" runtime-update-commit --data-dir "%DATA_DIR%" --rollback-dir "%ROLLBACK_RUNTIME%"
if errorlevel 1 call :UI install.runtime_tx_warning "%ROLLBACK_RUNTIME%"
:ROLLBACK_OLD_SERVICE_OK
set "RUNTIME_TX_READY=0"
call :UI install.rollback_ok
goto :FAILED

:ROLLBACK_NO_HEALTH
if "%ROLLBACK_APP_OK%"=="0" goto :ROLLBACK_INCOMPLETE
if "%ROLLBACK_RUNTIME_OK%"=="0" goto :ROLLBACK_INCOMPLETE
call :UI install.rollback_no_health
if defined ROLLBACK_RUNTIME if exist "%ROLLBACK_RUNTIME%\" call :UI install.runtime_transaction "%ROLLBACK_RUNTIME%"
goto :FAILED

:ROLLBACK_STOP_FAILED
call :UI install.rollback_stop_failed
if defined ROLLBACK_INSTALL call :UI install.application_rollback "%ROLLBACK_INSTALL%"
if defined ROLLBACK_RUNTIME call :UI install.runtime_transaction "%ROLLBACK_RUNTIME%"
goto :FAILED

:ROLLBACK_FILES_FAILED
call :UI install.rollback_files_failed
if defined ROLLBACK_INSTALL call :UI install.application_rollback "%ROLLBACK_INSTALL%"
if defined ROLLBACK_RUNTIME call :UI install.runtime_transaction "%ROLLBACK_RUNTIME%"
goto :FAILED

:ROLLBACK_RUNTIME_FAILED
call :UI install.rollback_runtime_failed "%ROLLBACK_RUNTIME%"
goto :FAILED

:ROLLBACK_HEALTH_FAILED
call :UI install.rollback_health_failed
if defined ROLLBACK_RUNTIME if exist "%ROLLBACK_RUNTIME%\" call :UI install.runtime_transaction "%ROLLBACK_RUNTIME%"
goto :FAILED

:ROLLBACK_INCOMPLETE
call :UI install.rollback_incomplete
if defined ROLLBACK_RUNTIME if exist "%ROLLBACK_RUNTIME%\" call :UI install.runtime_transaction "%ROLLBACK_RUNTIME%"
goto :FAILED

:INVALID_INSTANCE
if /I "%UI_LANGUAGE%"=="auto" set "UI_LANGUAGE=en"
call :UI common.invalid_instance "%SERVICE_INSTANCE%"
call :PAUSE_UI
exit /b 1

:UNKNOWN_ARGUMENT
echo ERROR: Unknown argument "%BAD_ARG%".
echo Supported: /validate, /SkipVcRedist, /LocalMachine, and an optional instance id.
goto :FAILED

:LOCAL_MACHINE_ARGUMENT_CONFLICT
call :UI install.local_argument_conflict
goto :FAILED

:LOCAL_MACHINE_ALREADY_INSTALLED
call :UI install.local_existing "%SERVICE_NAME%"
goto :FAILED

:LOCAL_MACHINE_LEFTOVERS
call :UI install.local_leftovers "%INSTALL_ROOT%" "%DATA_DIR%"
goto :FAILED

:NOT_ADMIN
if "%CRT_READY%"=="1" goto :NOT_ADMIN_UI
echo ERROR: Run this installer as Administrator.
goto :FAILED
:NOT_ADMIN_UI
call :UI install.not_admin
goto :FAILED
:PACKAGE_MISSING
if /I "%UI_LANGUAGE%"=="auto" set "UI_LANGUAGE=en"
if not "%CRT_READY%"=="1" goto :PACKAGE_MISSING_ASCII
if not exist "%HELPER%" goto :PACKAGE_MISSING_ASCII
call :UI install.package_missing
goto :FAILED
:PACKAGE_MISSING_ASCII
echo ERROR: The portable package is incomplete. Copy the entire folder again.
goto :FAILED
:PACKAGE_DAMAGED
if /I "%UI_LANGUAGE%"=="auto" set "UI_LANGUAGE=en"
if not "%CRT_READY%"=="1" goto :PACKAGE_DAMAGED_ASCII
call :UI install.package_damaged
goto :FAILED
:PACKAGE_DAMAGED_ASCII
echo ERROR: Package verification failed. Copy the entire folder again.
goto :FAILED
:HELPER_FAILED
if /I "%UI_LANGUAGE%"=="auto" set "UI_LANGUAGE=en"
if exist "%HELPER%" (
    call :UI install.helper_failed
) else (
    echo ERROR: SearchEngineConfig could not validate or generate settings.
)
goto :FAILED
:INSTALL_LEFTOVER_DELETE_FAILED
call :UI install.leftover_app_failed "%INSTALL_ROOT%"
goto :FAILED
:DATA_LEFTOVER_DELETE_FAILED
call :UI install.leftover_data_failed "%DATA_DIR%"
goto :FAILED
:FAILED_WITH_FILES
call :UI install.partial_files "%INSTALL_ROOT%" "%DATA_DIR%"
:FAILED
call :CLEANUP_TEMPS
if /I "%UI_LANGUAGE%"=="auto" set "UI_LANGUAGE=en"
if not "%CRT_READY%"=="1" goto :FAILED_ASCII
if not exist "%HELPER%" goto :FAILED_ASCII
call :UI install.failed
call :PAUSE_UI
exit /b 1
:FAILED_ASCII
echo.
echo Installation failed. Read the error above.
if not "%LOCAL_MACHINE_INSTALL%"=="1" pause
exit /b 1
:CANCELLED
call :CLEANUP_TEMPS
call :UI install.cancelled
call :PAUSE_UI
exit /b 1

:CLEANUP_TEMPS
REM Guard both empty variables and directory targets; DEL accepts directories.
if defined INSTANCE_TEMP if not exist "%INSTANCE_TEMP%\" del /Q "%INSTANCE_TEMP%" >nul 2>&1
if defined CONFIG_TEMP if not exist "%CONFIG_TEMP%\" del /Q "%CONFIG_TEMP%" >nul 2>&1
if defined ENDPOINT_TEMP if not exist "%ENDPOINT_TEMP%\" del /Q "%ENDPOINT_TEMP%" >nul 2>&1
if defined HELPER_OUTPUT if not exist "%HELPER_OUTPUT%\" del /Q "%HELPER_OUTPUT%" >nul 2>&1
exit /b 0

:CHOICE
call :UI common.select
choice.exe /C %~1 /N /M ""
exit /b %ERRORLEVEL%

:PAUSE_UI
if "%LOCAL_MACHINE_INSTALL%"=="1" exit /b 0
call :UI common.press_any_key
pause >nul
exit /b 0

:UI
"%HELPER%" script-message --language "%UI_LANGUAGE%" --id "%~1" --arg1 "%~2" --arg2 "%~3" --arg3 "%~4" --arg4 "%~5" --arg5 "%~6" --arg6 "%~7" --arg7 "%~8"
exit /b 0
