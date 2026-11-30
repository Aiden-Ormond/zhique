// 智阅 Windows 安装程序（Inno Setup 6）
// 由 CI 工作流在生成 智阅-Windows.exe 之后调用：
//   iscc installer/zhique.iss /DAppVersion=1.0.0 /DSourceExe=..\app\build\windows\x64\runner\Release

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceExe
  #define SourceExe "..\app\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6C1F3A6E-5D6B-4F1B-9A0E-3B7C2D4E8A11}
AppName=智阅
AppVersion={#AppVersion}
AppVerName=智阅 {#AppVersion}
AppPublisher=炸裂小學生
AppPublisherURL=
AppSupportURL=
AppUpdatesURL=
DefaultDirName={autopf}\智阅
DefaultGroupName=智阅
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=智阅-Windows-Setup
SetupIconFile=app_icon.ico
UninstallDisplayIcon={app}\智阅.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
MinVersion=10.0
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "chinesesimp"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加快捷方式:"; Flags: unchecked

[Files]
Source: "{#SourceExe}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\智阅"; Filename: "{app}\智阅.exe"; IconFilename: "{app}\智阅.exe"
Name: "{group}\卸载智阅"; Filename: "{uninstallexe}"
Name: "{autodesktop}\智阅"; Filename: "{app}\智阅.exe"; IconFilename: "{app}\智阅.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\智阅.exe"; Description: "启动智阅"; Flags: nowait postinstall skipifsilent
