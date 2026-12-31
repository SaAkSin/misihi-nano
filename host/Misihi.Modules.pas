{ The modules that were deployed with this program, by their names.

  The deployment diagram of Arti Studio puts them into the folder misihi next to the
  program: a folder for each module, and modules.json, which says how each one runs. Only
  the modules that the diagram lets the program call are there.

    Thumbnail := CallModule('picture', 'thumbnail', Data);

  The diagram can also change the modules while the program runs. Then misihi, which is a link
  on the server, leads to another folder. A thread sees it within a second and swaps the
  modules whose files or settings are different. Running calls end on the old ones. If one
  of the new modules does not work, all of the old ones stay. The file state/<process> in
  the new folder says how it went: ok, or failed: and the reason.

  Any number of threads may call. The program needs cthreads as its first unit. }
unit Misihi.Modules;

interface

uses
  SysUtils, Classes, SyncObjs, Misihi.Machine, Misihi.Pool;

type
  TDeployedModules = class
  private
    { FLink is the folder as the program knows it, and FFolder where it leads to. }
    FLink, FFolder: string;
    { See LookOf: as it was at the last look, and that of the modules that run }
    FSeen, FRuns: string;
    { FLock is for FItems and what is above. FSwapping also keeps others from making pools
      while the modules change, and always comes first. }
    FLock, FSwapping: TCriticalSection;
    { Name=the settings as JSON, with the pool once there is one }
    FItems: TStringList;
    FWatcher: TThread;
    procedure Swap(const Folder: string);
    procedure WriteState(const Folder, Text: string);
  public
    { Folder has modules.json. Without that file there are no modules. No machine starts yet. }
    constructor Create(const Folder: string);
    { No call may be running. }
    destructor Destroy; override;
    { Starts the machines at the first use. Raises EModule for a module that is not there.
      The pool stays the same one when the modules change. }
    function Pool(const Name: string): TModulePool;
    { Starts all of them now, so that the first calls do not wait }
    procedure Start;
    procedure GetNames(List: TStrings);
    { Looks for other modules now, and swaps them. The program does it by itself every
      second. False if nothing has changed. Raises EModule if the old ones had to stay }
    function Refresh: Boolean;
    property Folder: string read FFolder;
  end;

{ Those of this program. The environment variable MISIHI_MODULES may name another folder,
  such as one for tests. }
function DeployedModules: TDeployedModules;
{ See TModulePool.Call }
function CallModule(const Name, Func: string; const Data: RawByteString = ''): RawByteString;

implementation

uses
  BaseUnix, fpjson, jsonparser, Misihi.Image, Misihi.Settings;

const
  { A deployment looks for this text in the program, to see that it can change its modules. }
  SwapMark: string = 'misihi.modules.swap=1';

type
  TWatcher = class(TThread)
  private
    FModules: TDeployedModules;
    FWake: TEvent;
  protected
    procedure Execute; override;
  public
    constructor Create(AModules: TDeployedModules);
    destructor Destroy; override;
  end;

var
  Lock: TCriticalSection;
  Modules: TDeployedModules;

{ The next deployment leads the path of the program to another folder, while this program
  still ends its work. So the folder is the one that it was really started from. }
function ProgramFolder: string;
{$ifdef LINUX}
var
  Path: string;
{$endif}
begin
  Result := ExtractFilePath(ExpandFileName(ParamStr(0)));
  {$ifdef LINUX}
  Path := fpReadLink('/proc/self/exe');
  if Path <> '' then
    Result := ExtractFilePath(Path);
  {$endif}
end;

function DeployedModules: TDeployedModules;
var
  Folder: string;
begin
  Lock.Enter;
  try
    if Modules = nil then
    begin
      Folder := GetEnvironmentVariable('MISIHI_MODULES');
      if Folder = '' then
        Folder := ProgramFolder + 'misihi';
      Modules := TDeployedModules.Create(Folder);
    end;
    Result := Modules;
  finally
    Lock.Leave;
  end;
end;

function CallModule(const Name, Func: string; const Data: RawByteString): RawByteString;
begin
  Result := DeployedModules.Pool(Name).Call(Func, Data);
end;

{ TWatcher }

constructor TWatcher.Create(AModules: TDeployedModules);
begin
  FModules := AModules;
  FWake := TEvent.Create(nil, False, False, '');
  inherited Create(False);
end;

destructor TWatcher.Destroy;
begin
  Terminate;
  FWake.SetEvent;
  inherited Destroy;
  FWake.Free;
end;

procedure TWatcher.Execute;
begin
  while not Terminated do
  begin
    FWake.WaitFor(1000);
    if Terminated then Exit;
    try
      FModules.Refresh;
    except
      { The file of the state says it. }
    end;
  end;
end;

{ TDeployedModules }

{ Where the link leads to, or the folder itself }
function RealFolder(const Link: string): string;
begin
  Result := fpReadLink(ExcludeTrailingPathDelimiter(Link));
  if Result = '' then
    Result := Link
  else if Result[1] <> '/' then
    Result := ExtractFilePath(ExcludeTrailingPathDelimiter(Link)) + Result;
  Result := IncludeTrailingPathDelimiter(Result);
end;

{ Changes with the folder and with the list in it. Empty without a list }
function LookOf(const Folder: string): string;
var
  Info: Stat;
begin
  Result := '';
  if fpStat(Folder + 'modules.json', Info) = 0 then
    Result := Format('%s %d %d %d', [Folder, Info.st_ino, Info.st_size, Info.st_mtime]);
end;

{ Name=settings for each module in the folder. None without modules.json }
procedure ReadModules(const Folder: string; Items: TStrings);
var
  Data, List: TJSONData;
  I: Integer;
  Name: string;
begin
  if not FileExists(Folder + 'modules.json') then Exit;
  Data := nil;
  try
    try
      Data := GetJSON(LoadBytes(Folder + 'modules.json'));
    except
      on E: Exception do
        raise EModule.CreateFmt('%smodules.json cannot be read: %s', [Folder, E.Message]);
    end;
    List := nil;
    if Data is TJSONObject then
    begin
      if TJSONObject(Data).Get('version', 0) <> 1 then
        raise EModule.CreateFmt('%smodules.json has a version that this program does not know.',
          [Folder]);
      List := TJSONObject(Data).Find('modules', jtObject);
    end;
    if List = nil then
      raise EModule.CreateFmt('%smodules.json has no modules.', [Folder]);
    for I := 0 to List.Count - 1 do
    begin
      Name := TJSONObject(List).Names[I];
      { A module may not be outside of the folder. }
      if (Name = '') or (Name <> ExtractFileName(Name)) or (Name[1] = '.') or (Pos('=', Name) > 0) then
        raise EModule.CreateFmt('%smodules.json: %s is no name of a module.', [Folder, Name]);
      Items.Add(Name + '=' + List.Items[I].AsJSON);
    end;
  finally
    Data.Free;
  end;
end;

{ The same files. The settings are not looked at. The folder of the old ones may be gone. }
function SameModule(const One, Two: string): Boolean;
begin
  Result := FileExists(One + '/module.json') and (LoadBytes(One + '/module.json') = LoadBytes(Two + '/module.json')) and
    (LoadBytes(LoadModule(One).FileName) = LoadBytes(LoadModule(Two).FileName));
end;

constructor TDeployedModules.Create(const Folder: string);
begin
  inherited Create;
  FLink := IncludeTrailingPathDelimiter(ExpandFileName(Folder));
  FFolder := RealFolder(FLink);
  FSeen := LookOf(FFolder);
  FRuns := FSeen;
  FLock := TCriticalSection.Create;
  FSwapping := TCriticalSection.Create;
  FItems := TStringList.Create;
  FItems.CaseSensitive := True;
  ReadModules(FFolder, FItems);
  if FItems.Count = 0 then Exit;
  { The compiler leaves out what nobody uses. }
  if SwapMark = '' then Exit;
  WriteState(FFolder, 'ok');
  FWatcher := TWatcher.Create(Self);
end;

destructor TDeployedModules.Destroy;
var
  I: Integer;
begin
  FWatcher.Free;
  if FItems <> nil then
  begin
    if FItems.Count > 0 then
      DeleteFile(FFolder + 'state/' + IntToStr(GetProcessID));
    for I := 0 to FItems.Count - 1 do
      FItems.Objects[I].Free;
  end;
  FItems.Free;
  FSwapping.Free;
  FLock.Free;
  inherited Destroy;
end;

{ Only a deployment makes the folder state, for its own user. Without it nobody asks. }
procedure TDeployedModules.WriteState(const Folder, Text: string);
var
  Name: string;
begin
  Name := Folder + 'state/';
  if not DirectoryExists(Name) then Exit;
  try
    SaveBytes(Name + '.' + IntToStr(GetProcessID), Text + #10);
    RenameFile(Name + '.' + IntToStr(GetProcessID), Name + IntToStr(GetProcessID));
  except
    { The modules work without it. }
  end;
end;

function TDeployedModules.Pool(const Name: string): TModulePool;
var
  Settings: string;

  function Find: TModulePool;
  var
    I: Integer;
  begin
    FLock.Enter;
    try
      I := FItems.IndexOfName(Name);
      if I < 0 then
        raise EModule.CreateFmt('This program has no module %s. The deployment diagram says ' +
          'which ones it may call.', [Name]);
      Settings := FItems.ValueFromIndex[I];
      Result := TModulePool(FItems.Objects[I]);
    finally
      FLock.Leave;
    end;
  end;

begin
  Result := Find;
  if Result <> nil then Exit;
  FSwapping.Enter;
  try
    { Another thread may have made it by now. }
    Result := Find;
    if Result <> nil then Exit;
    Result := TModulePool.Create(FFolder + Name, Settings);
    FLock.Enter;
    FItems.Objects[FItems.IndexOfName(Name)] := Result;
    FLock.Leave;
  finally
    FSwapping.Leave;
  end;
end;

{ The callers have FSwapping. After an exception everything is as before. }
procedure TDeployedModules.Swap(const Folder: string);
var
  Items, Swapped: TStringList;
  Made: TList;
  Old: TModulePool;
  I, Before: Integer;
  Name, Settings: string;
begin
  Items := TStringList.Create;
  Items.CaseSensitive := True;
  Swapped := TStringList.Create;
  Made := TList.Create;
  try
    try
      ReadModules(Folder, Items);
      for I := 0 to FItems.Count - 1 do
        if Items.IndexOfName(FItems.Names[I]) < 0 then
          raise EModule.CreateFmt('The module %s cannot be taken from a program that runs.',
            [FItems.Names[I]]);
      for I := 0 to Items.Count - 1 do
      begin
        Name := Items.Names[I];
        Settings := Items.ValueFromIndex[I];
        Before := FItems.IndexOfName(Name);
        Old := nil;
        if Before >= 0 then
          Old := TModulePool(FItems.Objects[Before]);
        Items.Objects[I] := Old;
        if (Before >= 0) and (Folder <> FFolder) and (FItems.ValueFromIndex[Before] = Settings) and
          SameModule(FFolder + Name, Folder + Name) then
          Continue;
        if Old <> nil then
        begin
          Old.HotSwap(Folder + Name, Settings);
          Swapped.Add(FItems[Before]);
          Swapped.Objects[Swapped.Count - 1] := Old;
        end
        else
        begin
          { Nobody has called it yet. This shows whether it works. }
          Items.Objects[I] := TModulePool.Create(Folder + Name, Settings);
          Made.Add(Items.Objects[I]);
        end;
      end;
    except
      for I := 0 to Swapped.Count - 1 do
        try
          TModulePool(Swapped.Objects[I]).HotSwap(FFolder + Swapped.Names[I], Swapped.ValueFromIndex[I]);
        except
          { The first reason is the one that counts. }
        end;
      for I := 0 to Made.Count - 1 do
        TModulePool(Made[I]).Free;
      raise;
    end;
    FLock.Enter;
    FItems.Assign(Items);
    FFolder := Folder;
    FLock.Leave;
  finally
    Made.Free;
    Swapped.Free;
    Items.Free;
  end;
end;

function TDeployedModules.Refresh: Boolean;
var
  Folder, Look, Text: string;
  I: Integer;
begin
  Result := False;
  FSwapping.Enter;
  try
    Folder := RealFolder(FLink);
    Look := LookOf(Folder);
    if (Look = '') or (Look = FSeen) then Exit;
    FSeen := Look;
    try
      { The link may lead back to them after a failure. }
      if Look <> FRuns then
      begin
        Swap(Folder);
        FRuns := Look;
        Result := True;
      end;
      Text := 'ok';
      for I := 0 to FItems.Count - 1 do
        Text := Text + #10 + FItems.Names[I] + ' ' + LoadModule(Folder + FItems.Names[I]).Version;
      WriteState(Folder, Text);
    except
      on E: Exception do
      begin
        WriteState(Folder, 'failed: ' + E.Message);
        raise;
      end;
    end;
  finally
    FSwapping.Leave;
  end;
end;

procedure TDeployedModules.Start;
var
  Names: TStringList;
  I: Integer;
begin
  Names := TStringList.Create;
  try
    GetNames(Names);
    for I := 0 to Names.Count - 1 do
      Pool(Names[I]);
  finally
    Names.Free;
  end;
end;

procedure TDeployedModules.GetNames(List: TStrings);
var
  I: Integer;
begin
  List.Clear;
  FLock.Enter;
  for I := 0 to FItems.Count - 1 do
    List.Add(FItems.Names[I]);
  FLock.Leave;
end;

initialization
  Lock := TCriticalSection.Create;

finalization
  Modules.Free;
  Lock.Free;
end.
