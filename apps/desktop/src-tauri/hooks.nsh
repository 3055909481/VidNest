; VidNest NSIS 安装钩子
; 覆盖安装前先结束正在运行的客户端与内置 mpv 播放核心，
; 否则 vidnest-desktop.exe / mpv.exe 被占用会弹出
; "Error opening file for writing: ...\mpv.exe"。

!macro NSIS_HOOK_PREINSTALL
  DetailPrint "正在关闭正在运行的客户端与播放核心..."
  ; /T 连同子进程一起结束；忽略未运行时的错误码
  nsExec::ExecToLog 'cmd /c taskkill /F /IM vidnest-desktop.exe /T >NUL 2>&1'
  nsExec::ExecToLog 'cmd /c taskkill /F /IM VidRidge.exe /T >NUL 2>&1'
  nsExec::ExecToLog 'cmd /c taskkill /F /IM mpv.exe /T >NUL 2>&1'
  ; 等系统释放文件句柄（Windows 对刚退出的进程句柄回收有延迟）
  Sleep 1500
  ; 二次确认，防止 mpv 被客户端拉起或残留多个实例
  nsExec::ExecToLog 'cmd /c taskkill /F /IM vidnest-desktop.exe /T >NUL 2>&1'
  nsExec::ExecToLog 'cmd /c taskkill /F /IM VidRidge.exe /T >NUL 2>&1'
  nsExec::ExecToLog 'cmd /c taskkill /F /IM mpv.exe /T >NUL 2>&1'
  Sleep 600
!macroend

!macro NSIS_HOOK_POSTINSTALL
  ; 通知资源管理器刷新图标/关联缓存，避免覆盖升级后任务栏、开始菜单仍沿用旧图标
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
  ; 应用内静默更新（Tauri updater 以 /S 运行安装器）结束后自动拉起新版客户端；
  ; 手动双击安装时保持由完成页「运行」复选框控制，不重复启动。
  IfSilent 0 VidNestSkipUpdateRelaunch
  IfFileExists "$INSTDIR\vidnest-desktop.exe" 0 VidNestSkipUpdateRelaunch
  Exec '"$INSTDIR\vidnest-desktop.exe"'
  VidNestSkipUpdateRelaunch:
!macroend

!macro NSIS_HOOK_PREUNINSTALL
  DetailPrint "正在关闭正在运行的客户端与播放核心..."
  nsExec::ExecToLog 'cmd /c taskkill /F /IM vidnest-desktop.exe /T >NUL 2>&1'
  nsExec::ExecToLog 'cmd /c taskkill /F /IM VidRidge.exe /T >NUL 2>&1'
  nsExec::ExecToLog 'cmd /c taskkill /F /IM mpv.exe /T >NUL 2>&1'
  Sleep 1200
!macroend
