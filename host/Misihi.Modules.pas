{ The modules that were deployed with this program, by their names.

  The deployment diagram of Arti Studio puts them into the folder misihi next to the
  program: a folder for each module, and modules.json, which says how each one runs. Only
  the modules that the diagram lets the program call are there.

    Thumbnail := CallModule('picture', 'thumbnail', Data);

  Any number of threads may call. The program needs cthreads as its first unit. }
unit Misihi.Modules;

interface

uses
  SysUtils, Classes, SyncObjs, Misihi.Machine, Misihi.Pool;

type
  TDeployedModules = class
  private
    FFolder: string;
    FLock: TCriticalSection;
    { Name=the settings as JSON, with the pool once there is one }
    FItems: TStringList;
    procedure Load;
  public
    { Folder has modules.json. Without that file there are no modules. No machine starts yet. }
    constructor Create(const Folder: string);
    { No call may be running. }
    destructor Destroy; override;
    { Starts the machines at the first use. Raises EModule for a module that is not there }
    function Pool(const Name: string): TModulePool;
    { Starts all of them now, so that the first calls do not wait }
    procedure Start;
    procedure GetNames(List: TStrings);
    property Folder: string read FFolder;
  end;

{ Those of this program. The environment variable MISIHI_MODULES may name another folder,
  such as one for tests. }
function DeployedModules: TDeployedModules;
{ See TModulePool.Call }
function CallModule(const Name, Func: string; const Data: RawByteString = ''): RawByteString;

implementation

uses
  BaseUnix, fpjson, jsonparser, Misihi.Image;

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

{ TDeployedModules }

constructor TDeployedModules.Create(const Folder: string);
begin
  inherited Create;
  FFolder := IncludeTrailingPathDelimiter(ExpandFileName(Folder));
  FLock := TCriticalSection.Create;
  FItems := TStringList.Create;
  FItems.CaseSensitive := True;
  Load;
end;

destructor TDeployedModules.Destroy;
var
  I: Integer;
begin
  if FItems <> nil then
    for I := 0 to FItems.Count - 1 do
      FItems.Objects[I].Free;
  FItems.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TDeployedModules.Load;
var
  Data, List: TJSONData;
  I: Integer;
  Name: string;
begin
  if not FileExists(FFolder + 'modules.json') then Exit;
  Data := nil;
  try
    try
      Data := GetJSON(LoadBytes(FFolder + 'modules.json'));
    except
      on E: Exception do
        raise EModule.CreateFmt('%smodules.json cannot be read: %s', [FFolder, E.Message]);
    end;
    List := nil;
    if Data is TJSONObject then
    begin
      if TJSONObject(Data).Get('version', 0) <> 1 then
        raise EModule.CreateFmt('%smodules.json has a version that this program does not know.',
          [FFolder]);
      List := TJSONObject(Data).Find('modules', jtObject);
    end;
    if List = nil then
      raise EModule.CreateFmt('%smodules.json has no modules.', [FFolder]);
    for I := 0 to List.Count - 1 do
    begin
      Name := TJSONObject(List).Names[I];
      { A module may not be outside of the folder. }
      if (Name = '') or (Name <> ExtractFileName(Name)) or (Name[1] = '.') or (Pos('=', Name) > 0) then
        raise EModule.CreateFmt('%smodules.json: %s is no name of a module.', [FFolder, Name]);
      FItems.Add(Name + '=' + List.Items[I].AsJSON);
    end;
  finally
    Data.Free;
  end;
end;

function TDeployedModules.Pool(const Name: string): TModulePool;
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FItems.IndexOfName(Name);
    if I < 0 then
      raise EModule.CreateFmt('This program has no module %s. The deployment diagram says ' +
        'which ones it may call.', [Name]);
    if FItems.Objects[I] = nil then
      FItems.Objects[I] := TModulePool.Create(FFolder + Name, FItems.ValueFromIndex[I]);
    Result := TModulePool(FItems.Objects[I]);
  finally
    FLock.Leave;
  end;
end;

procedure TDeployedModules.Start;
var
  I: Integer;
begin
  { The names never change after Load. }
  for I := 0 to FItems.Count - 1 do
    Pool(FItems.Names[I]);
end;

procedure TDeployedModules.GetNames(List: TStrings);
var
  I: Integer;
begin
  List.Clear;
  for I := 0 to FItems.Count - 1 do
    List.Add(FItems.Names[I]);
end;

initialization
  Lock := TCriticalSection.Create;

finalization
  Modules.Free;
  Lock.Free;
end.
