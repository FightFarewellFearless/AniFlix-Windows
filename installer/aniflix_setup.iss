#ifndef AppVersion
  #define AppVersion "0.1.0"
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
ChangesAssociations=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "associatecbz"; Description: "Asosiasikan file komik .cbz dengan AniFlix"; GroupDescription: "Asosiasi File:"

[Registry]
Root: HKCU; Subkey: "Software\Classes\.cbz"; ValueType: string; ValueName: ""; ValueData: "AniFlix.CBZ"; Flags: uninsdeletevalue; Tasks: associatecbz
Root: HKCU; Subkey: "Software\Classes\AniFlix.CBZ"; ValueType: string; ValueName: ""; ValueData: "AniFlix Comic Book Archive (.cbz)"; Flags: uninsdeletekey; Tasks: associatecbz
Root: HKCU; Subkey: "Software\Classes\AniFlix.CBZ\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\aniflix.exe,0"; Tasks: associatecbz
Root: HKCU; Subkey: "Software\Classes\AniFlix.CBZ\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\aniflix.exe"" ""%1"""; Tasks: associatecbz

[Files]
Source: "{#ReleaseBuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\AniFlix"; Filename: "{app}\aniflix.exe"
Name: "{group}\{cm:UninstallProgram,AniFlix}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\AniFlix"; Filename: "{app}\aniflix.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\aniflix.exe"; Description: "{cm:LaunchProgram,AniFlix}"; Flags: nowait postinstall skipifsilent
