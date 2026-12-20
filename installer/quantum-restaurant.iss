; Windows installer for Quantum Restaurant (Inno Setup 6).
;
; Build after `flutter build windows` and `dart run flutter_launcher_icons`:
;   iscc /DAppVersion=1.0.0 installer\quantum-restaurant.iss
; Output: dist\quantum-restaurant-setup.exe
;
; Data safety: the database lives in %APPDATA%\QuantumRestaurant (see
; lib/windows_data.dart), never in the app folder. This setup never ships,
; replaces or deletes anything there. An upgrade only replaces the program
; files, and uninstalling keeps the data unless the user says to delete it.
; The AppId below must never change, or upgrades won't find the old install.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppName "Quantum Restaurant"
#define AppExe "restaurant_manager.exe"
#define DataFolder "QuantumRestaurant"
; "{{" is how Inno writes a literal "{" in AppId.
#define AppIdValue "{{6839F3F3-7407-45DE-8848-6B5B3902BDE5}"
#define UninstName "{6839F3F3-7407-45DE-8848-6B5B3902BDE5}_is1"
#if FileExists(AddBackslash(CompilerPath) + "Languages\Arabic.isl")
  #define HasArabic
#endif

[Setup]
AppId={#AppIdValue}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Quantum Billing, LLC
AppPublisherURL=https://www.quantum-billing.com/en
AppSupportURL=https://github.com/Quantum-Billing-Company/restaurant
AppUpdatesURL=https://github.com/Quantum-Billing-Company/restaurant/releases
VersionInfoVersion={#AppVersion}
; Per-user install (no admin prompt), so the app can update itself.
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
UsePreviousAppDir=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=quantum-restaurant-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
#ifdef HasArabic
Name: "ar"; MessagesFile: "compiler:Languages\Arabic.isl"
#endif

[CustomMessages]
en.Upgrade=Version %1 is installed. Setup will update it to %2.%nYour data in %3 is kept as it is.
en.Downgrade=A newer version (%1) is already installed. Install version %2 over it?%nYour data is kept either way.
en.DataHere=Data folder (kept): %1
en.BadDir=Choose another folder. The app's data folder can't hold the program files.
en.DeleteData=Also delete your data (orders, clients, price list, invoices and settings) in:%n%1%n%nChoose No to keep it for a later install. Deleting can't be undone.
#ifdef HasArabic
ar.Upgrade=الإصدار %1 مثبت. سيحدّثه الإعداد إلى %2.%nتبقى بياناتك في %3 كما هي.
ar.Downgrade=إصدار أحدث (%1) مثبت بالفعل. هل تريد تثبيت الإصدار %2 فوقه؟%nتبقى بياناتك في الحالتين.
ar.DataHere=مجلد البيانات (محفوظ): %1
ar.BadDir=اختر مجلداً آخر. لا يمكن وضع ملفات البرنامج في مجلد بيانات التطبيق.
ar.DeleteData=هل تريد حذف بياناتك أيضاً (الطلبات والعملاء وقائمة الأسعار والفواتير والإعدادات) في:%n%1%n%nاختر لا للاحتفاظ بها لتثبيت لاحق. لا يمكن التراجع عن الحذف.
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Program files only. A database that somehow sits in the build folder is never shipped.
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.db,*.db-wal,*.db-shm,*.db-journal,.dart_tool,.update-test"

[Dirs]
; Made for the app, and never removed by the uninstaller.
Name: "{userappdata}\{#DataFolder}"; Flags: uninsneveruninstall

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
; The app's own updater runs setup silently with /RELAUNCH to open the app again afterwards.
Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Flags: nowait; Check: Relaunch

[Code]
const
  UninstKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{#UninstName}';

function DataDir: String;
begin
  Result := ExpandConstant('{userappdata}\{#DataFolder}');
end;

function PrevVersion: String;
begin
  Result := '';
  if not RegQueryStringValue(HKA, UninstKey, 'DisplayVersion', Result) then
    Result := '';
end;

function Relaunch: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/RELAUNCH') = 0 then
      Result := True;
end;

{ -1, 0 or 1 as version A is lower, equal or higher than B (numbers split by dots). }
function CompareVersions(A, B: String): Integer;
var
  PA, PB, NA, NB: Integer;
begin
  Result := 0;
  while (Result = 0) and ((A <> '') or (B <> '')) do
  begin
    PA := Pos('.', A); PB := Pos('.', B);
    if PA = 0 then begin NA := StrToIntDef(A, 0); A := ''; end
    else begin NA := StrToIntDef(Copy(A, 1, PA - 1), 0); Delete(A, 1, PA); end;
    if PB = 0 then begin NB := StrToIntDef(B, 0); B := ''; end
    else begin NB := StrToIntDef(Copy(B, 1, PB - 1), 0); Delete(B, 1, PB); end;
    if NA < NB then Result := -1 else if NA > NB then Result := 1;
  end;
end;

function InitializeSetup: Boolean;
var
  Prev: String;
begin
  Result := True;
  Prev := PrevVersion;
  if (Prev <> '') and (CompareVersions(Prev, '{#AppVersion}') > 0) then
    Result := SuppressibleMsgBox(FmtMessage(CustomMessage('Downgrade'), [Prev, '{#AppVersion}']),
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDYES) = IDYES;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Dir, Data: String;
begin
  Result := True;
  if CurPageID = wpSelectDir then
  begin
    Dir := Lowercase(AddBackslash(WizardDirValue));
    Data := Lowercase(AddBackslash(DataDir));
    if (Pos(Data, Dir) = 1) or (Pos(Dir, Data) = 1) then
    begin
      SuppressibleMsgBox(CustomMessage('BadDir'), mbError, MB_OK, IDOK);
      Result := False;
    end;
  end;
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo, MemoTypeInfo,
  MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  Prev: String;
begin
  Prev := PrevVersion;
  Result := '';
  if Prev <> '' then
    Result := FmtMessage(CustomMessage('Upgrade'), [Prev, '{#AppVersion}', DataDir]) + NewLine + NewLine;
  Result := Result + MemoDirInfo + NewLine + NewLine + FmtMessage(CustomMessage('DataHere'), [DataDir]);
  if MemoTasksInfo <> '' then
    Result := Result + NewLine + NewLine + MemoTasksInfo;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  { The data stays unless the user, asked here, says to delete it. A silent uninstall never deletes it. }
  if (CurUninstallStep = usPostUninstall) and DirExists(DataDir) and not UninstallSilent then
    if MsgBox(FmtMessage(CustomMessage('DeleteData'), [DataDir]), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(DataDir, True, True, True);
end;
