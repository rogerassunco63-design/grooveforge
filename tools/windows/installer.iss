; The Windows installer of the test version (Inno Setup). It installs for the
; person alone, so it asks for no administrator.
; Source: the folder that `flutter build windows` made, given as /DBundle=.
[Setup]
AppId={{6C1C5D5E-3E0B-4B55-9B6B-0D3B6B0F7A21}
AppName=GrooveForge Teste
AppVersion={#Number}
DefaultDirName={localappdata}\Programs\GrooveForge Teste
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=GrooveForge-Teste-Windows-{#Number}
OutputDir={#Output}
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\grooveforge.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "ptbr"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autodesktop}\GrooveForge Teste"; Filename: "{app}\grooveforge.exe"
Name: "{autoprograms}\GrooveForge Teste"; Filename: "{app}\grooveforge.exe"

[Run]
Filename: "{app}\grooveforge.exe"; Description: "Abrir agora"; Flags: nowait postinstall skipifsilent
