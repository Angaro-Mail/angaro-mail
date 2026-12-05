; Installer für Angaro Mail unter Windows (Inno Setup 6).
; Baut die CI (Build → windows): iscc /DAppVersion=1.0.0 /DSourceDir=…\Release tool\windows\angaro.iss
; Installiert ohne Administratorrechte für den angemeldeten Benutzer (Updates einfach drüber installieren).

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#define AppName "Angaro Mail"
#define AppExe "angaro.exe"

[Setup]
; Feste ID – nie ändern, sonst erkennt Windows Updates nicht als dieselbe App
AppId={{9EDD45E0-F195-4124-BDEC-E485AF7E9A3E}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Daniel Painter
AppPublisherURL=https://angaro.io
AppSupportURL=https://angaro.io/de/support
AppUpdatesURL=https://angaro.io
AppCopyright=© Daniel Painter
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} Setup
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\dist
OutputBaseFilename=Angaro-Mail-Setup-{#AppVersion}
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
WizardStyle=modern
; Gestaltung: Pferd + Schriftzug links (Willkommen/Fertig), „A“ rechts oben – erzeugt von tool/windows/make_art.py
WizardImageFile=art\wizard-164x314.bmp,art\wizard-192x386.bmp,art\wizard-246x459.bmp,art\wizard-273x556.bmp,art\wizard-328x604.bmp,art\wizard-355x700.bmp,art\wizard-410x797.bmp
WizardSmallImageFile=art\small-55x55.bmp,art\small-64x68.bmp,art\small-83x80.bmp,art\small-92x97.bmp,art\small-110x106.bmp,art\small-119x123.bmp,art\small-138x140.bmp
WizardImageStretch=no
DisableWelcomePage=no
Compression=lzma2/max
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
ShowLanguageDialog=auto

[Languages]
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "pt"; MessagesFile: "compiler:Languages\Portuguese.isl"
Name: "nl"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "cs"; MessagesFile: "compiler:Languages\Czech.isl"
Name: "da"; MessagesFile: "compiler:Languages\Danish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
; Startmenü-Eintrag mit App-ID: ohne ihn zeigt Windows keine Benachrichtigungen der App (gleiche ID wie in notifications.dart)
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; AppUserModelID: "Angaro.Mail"; AppUserModelToastActivatorCLSID: "6B1D4C2E-3F0A-4A8E-9B57-0C7E2D9A41F3"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon
; Explorer: Rechtsklick › Senden an › Angaro Mail – Dateien kommen als Startparameter, Angaro öffnet eine neue Mail mit Anhängen
Name: "{usersendto}\{#AppName}"; Filename: "{app}\{#AppExe}"; IconFilename: "{app}\{#AppExe}"

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
