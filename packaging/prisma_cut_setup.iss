; Script de Instalador Oficial — Prisma Cut (Windows x64)

[Setup]
AppId={{8F4B2C9A-1D3E-4A7B-9C2F-6E5D1A8B3C4E}
AppName=Prisma Cut
AppVersion=1.0.2
AppVerName=Prisma Cut 1.0.2
AppPublisher=Prisma Cut
DefaultDirName={autopf}\Prisma Cut
DefaultGroupName=Prisma Cut
AllowNoIcons=yes
SetupIconFile=..\frontend\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\PrismaCut.exe
OutputDir=..\dist
OutputBaseFilename=PrismaCut-Setup-1.0.2-win64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "portuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\frontend\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\backend\dist\prisma_cut_backend\*"; DestDir: "{app}\backend"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "C:\Users\Voidc\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-9.1-full_build\bin\ffmpeg.exe"; DestDir: "{app}\bin"; Flags: ignoreversion
Source: "C:\Users\Voidc\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-9.1-full_build\bin\ffprobe.exe"; DestDir: "{app}\bin"; Flags: ignoreversion

[Icons]
Name: "{group}\Prisma Cut"; Filename: "{app}\PrismaCut.exe"; IconFilename: "{app}\PrismaCut.exe"
Name: "{group}\{cm:UninstallProgram,Prisma Cut}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Prisma Cut"; Filename: "{app}\PrismaCut.exe"; IconFilename: "{app}\PrismaCut.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\PrismaCut.exe"; Description: "{cm:LaunchProgram,Prisma Cut}"; Flags: nowait postinstall skipifsilent
