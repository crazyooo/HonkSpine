# Only the NSIS installer registers links. The portable app never claims them.
!macro customInstall
  WriteRegStr HKCU "Software\Classes\honkspine" "" "URL:HonkSpine"
  WriteRegStr HKCU "Software\Classes\honkspine" "URL Protocol" ""
  WriteRegStr HKCU "Software\Classes\honkspine\DefaultIcon" "" '"$INSTDIR\${APP_EXECUTABLE_FILENAME}",0'
  WriteRegStr HKCU "Software\Classes\honkspine\shell\open\command" "" '"$INSTDIR\${APP_EXECUTABLE_FILENAME}" -- "%1"'
!macroend

!macro customUnInstall
  Push $0
  ReadRegStr $0 HKCU "Software\Classes\honkspine\shell\open\command" ""
  ${If} $0 == '"$INSTDIR\${APP_EXECUTABLE_FILENAME}" -- "%1"'
    DeleteRegKey HKCU "Software\Classes\honkspine"
  ${EndIf}
  Pop $0
!macroend
