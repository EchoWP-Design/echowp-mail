; Inno-Setup-Skript für den Windows-Installer von EchoWP-Mail
[Setup]
AppId={{8C3F2A1E-5B7D-4E9A-A1C2-3D4E5F607182}
AppName=EchoWP-Mail
AppVersion=6.6.10
AppPublisher=EchoWP
DefaultDirName={autopf}\EchoWP-Mail
DefaultGroupName=EchoWP-Mail
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=EchoWP-Mail-Setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\echowp_mail.exe
WizardStyle=modern
CloseApplications=yes
ChangesAssociations=yes

[Languages]
Name: "german"; MessagesFile: "compiler:Languages\German.isl"

[Tasks]
Name: "desktopicon"; Description: "Verknüpfung auf dem Desktop erstellen"; GroupDescription: "Zusätzliche Verknüpfungen:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\EchoWP-Mail"; Filename: "{app}\echowp_mail.exe"
Name: "{autodesktop}\EchoWP-Mail"; Filename: "{app}\echowp_mail.exe"; Tasks: desktopicon

; Als Mail-Programm anmelden (mailto, webcal, .eml/.msg/.mbox/.ics/.vcf). Die Wahl als Standard trifft
; Windows in „Standard-Apps“ – in EchoWP-Mail: Einstellungen → „Als Standard-Mail-Programm festlegen“.
[Registry]
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mailto"; ValueType: string; ValueName: ""; ValueData: "URL:E-Mail-Link (mailto)"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mailto"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mailto\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mailto\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.webcal"; ValueType: string; ValueName: ""; ValueData: "URL:Kalender-Abo (webcal)"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.webcal"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.webcal\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.webcal\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.eml"; ValueType: string; ValueName: ""; ValueData: "E-Mail-Nachricht"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.eml\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.eml\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.eml\OpenWithProgids"; ValueType: string; ValueName: "EchoWP.Mail.eml"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.msg"; ValueType: string; ValueName: ""; ValueData: "Outlook-Nachricht"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.msg\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.msg\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.msg\OpenWithProgids"; ValueType: string; ValueName: "EchoWP.Mail.msg"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mbox"; ValueType: string; ValueName: ""; ValueData: "Mail-Archiv (mbox)"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mbox\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.mbox\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.mbox\OpenWithProgids"; ValueType: string; ValueName: "EchoWP.Mail.mbox"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.ics"; ValueType: string; ValueName: ""; ValueData: "Kalender-Termin (iCalendar)"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.ics\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.ics\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.ics\OpenWithProgids"; ValueType: string; ValueName: "EchoWP.Mail.ics"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.vcf"; ValueType: string; ValueName: ""; ValueData: "Kontakt (vCard)"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.vcf\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Classes\EchoWP.Mail.vcf\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.vcf\OpenWithProgids"; ValueType: string; ValueName: "EchoWP.Mail.vcf"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail"; ValueType: string; ValueName: ""; ValueData: "EchoWP-Mail"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"""
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "EchoWP-Mail"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "E-Mail, Kalender und Kontakte von EchoWP"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: """{app}\echowp_mail.exe"",0"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\FileAssociations"; ValueType: string; ValueName: ".eml"; ValueData: "EchoWP.Mail.eml"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\FileAssociations"; ValueType: string; ValueName: ".msg"; ValueData: "EchoWP.Mail.msg"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mbox"; ValueData: "EchoWP.Mail.mbox"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ics"; ValueData: "EchoWP.Mail.ics"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\FileAssociations"; ValueType: string; ValueName: ".vcf"; ValueData: "EchoWP.Mail.vcf"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\URLAssociations"; ValueType: string; ValueName: "mailto"; ValueData: "EchoWP.Mail.mailto"
Root: HKA; Subkey: "Software\Clients\Mail\EchoWP-Mail\Capabilities\URLAssociations"; ValueType: string; ValueName: "webcal"; ValueData: "EchoWP.Mail.webcal"
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "EchoWP-Mail"; ValueData: "Software\Clients\Mail\EchoWP-Mail\Capabilities"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\echowp_mail.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\echowp_mail.exe"" ""%1"""; Flags: uninsdeletekey

[Run]
Filename: "{app}\echowp_mail.exe"; Description: "EchoWP-Mail starten"; Flags: nowait postinstall skipifsilent
; Update aus der App (/UPDATE=1, still): danach automatisch neu starten
Filename: "{app}\echowp_mail.exe"; Flags: nowait; Check: IsAppUpdate

[Code]
function IsAppUpdate: Boolean;
begin
  Result := ExpandConstant('{param:UPDATE|0}') = '1';
end;
