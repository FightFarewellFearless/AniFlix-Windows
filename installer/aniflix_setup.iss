#ifndef AppVersion
  #define AppVersion "2.2.0"
#endif

#ifndef OutputFilename
  #define OutputFilename "AniFlix-Windows-setup"
#endif

#ifndef ReleaseBuildDir
  #define ReleaseBuildDir "..\build\windows\x64\runner\Release"
#endif

#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
AppId={{8E9B3F42-5C2A-4D7E-9B1F-6A4C2E8D1F90}}
AppName=AniFlix
AppVersion={#AppVersion}
AppVerName=AniFlix {#AppVersion}
AppPublisher=FightFarewellFearless
AppPublisherURL=https://github.com/FightFarewellFearless/Aniflix-Windows
AppSupportURL=https://github.com/FightFarewellFearless/Aniflix-Windows/issues
AppUpdatesURL=https://github.com/FightFarewellFearless/Aniflix-Windows/releases
DefaultDirName={localappdata}\AniFlix
DefaultGroupName=AniFlix
AllowNoIcons=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
CloseApplicationsFilter=aniflix.exe
RestartApplications=yes
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\aniflix.exe
OutputDir={#OutputDir}
OutputBaseFilename={#OutputFilename}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#ReleaseBuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\AniFlix"; Filename: "{app}\aniflix.exe"
Name: "{group}\{cm:UninstallProgram,AniFlix}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\AniFlix"; Filename: "{app}\aniflix.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\aniflix.exe"; Description: "{cm:LaunchProgram,AniFlix}"; Flags: nowait postinstall skipifsilent
