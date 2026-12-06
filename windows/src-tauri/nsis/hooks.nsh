!macro _MIFIBAR_STOP_RUNNING_INSTANCE
  nsis_tauri_utils::FindProcessCurrentUser "${MAINBINARYNAME}.exe"
  Pop $R0
  ${If} $R0 = 0
    nsis_tauri_utils::KillProcessCurrentUser "${MAINBINARYNAME}.exe"
    Pop $R0
    Sleep 400
  ${EndIf}
!macroend

!macro NSIS_HOOK_PREINSTALL
  ; Silently stop any running tray instance before overwriting MiFiBar.exe (no confusing popup)
  !insertmacro _MIFIBAR_STOP_RUNNING_INSTANCE
!macroend

!macro NSIS_HOOK_PREUNINSTALL
  ; Silently stop any running tray instance before uninstalling (no confusing "点击确定以终止运行" popup)
  !insertmacro _MIFIBAR_STOP_RUNNING_INSTANCE

  ; Clean up HKCU Run & StartupApproved autostart entries on full uninstall (skip during in-place `/UPDATE`)
  ${If} $UpdateMode <> 1
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "MiFiBar"
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" "MiFiBar"
  ${EndIf}
!macroend
