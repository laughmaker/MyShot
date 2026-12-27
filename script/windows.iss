[Setup]
AppId=io.github.laughmaker.myshot
AppName=MyShot
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}.0
AppPublisher=laughmaker
AppPublisherURL=https://github.com/laughmaker/MyShot
AppSupportURL=https://github.com/laughmaker/MyShot/issues
DefaultDirName={localappdata}\Programs\MyShot
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile={#AppIcon}
UninstallDisplayIcon={app}\MyShot.exe
OutputBaseFilename=MyShot-{#AppVersion}-Windows-x64-Setup
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "{#SourceApp}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\MyShot"; Filename: "{app}\MyShot.exe"

[Run]
Filename: "{app}\MyShot.exe"; Description: "Launch MyShot"; Flags: postinstall nowait skipifsilent
