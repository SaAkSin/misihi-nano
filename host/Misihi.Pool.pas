{ Keeps machines of a module ready, and changes to a new version while calls go on.

  Any number of threads may use a pool. The program needs cthreads as its first unit. }
unit Misihi.Pool;

interface

uses
  SysUtils, Classes, SyncObjs, Misihi.Image, Misihi.Machine, Misihi.Settings;

type
  { No machine was free in time. The function was not started, so the caller may try again. }
  EModuleBusy = class(EModule);
  { The new module has another declaration than the one that runs. }
  EModuleOther = class(EModule);

  TPoolStatus = record
    Version: string;
    { Machines of this version that wait for a call }
    Idle: Integer;
    { Machines of this version that work or start }
    Busy: Integer;
    { Calls that wait for a machine }
    Waiting: Integer;
    { Why the last machine that nobody waited for did not start. Empty after a success }
    Error: string;
  end;

  { A version of the module with its machines. Only the pool uses it. }
  TPoolVersion = class
  private
    Settings: TModuleSettings;
    { A copy: the folder may change while machines still start from it. }
    Directory, FileName: string;
    { See InterfacesOf }
    Interfaces: string;
    { See CallbacksOf }
    Callbacks: string;
    { The one that was used last is at the end, and is the next. }
    Idle: TList;
    { Of all machines, also those that work, start or end }
    Count: Integer;
  public
    constructor Create(const ASettings: TModuleSettings);
    destructor Destroy; override;
  end;

  TModulePool = class
  private
    FLock: TCriticalSection;
    FSwapping: TCriticalSection;
    FCurrent: TPoolVersion;
    FWaiting: TList;
    FKeeper: TThread;
    FKick: TEvent;
    FError: string;
    FLinger: Integer;
    function Start(Version: TPoolVersion; Limit: QWord): TMachine;
    function Take(Limit: QWord; out Version: TPoolVersion): TMachine;
    procedure Give(Version: TPoolVersion; Machine: TMachine);
    procedure Drop(Version: TPoolVersion; Machine: TMachine);
    procedure DropUnused;
    procedure Fill;
    procedure WakeOne;
  public
    { Folder has module.json. Changes: see LoadModule. The machines are ready after it. }
    constructor Create(const Folder: string; const Changes: string = '');
    { No call may be running. }
    destructor Destroy; override;
    { Raises what TMachine.Call raises, or EModuleBusy. Never calls a function twice. Timeout
      can only make the time of the settings shorter. 0 leaves it. Caller is for callbacks: the
      program on another computer that calls. }
    function Call(const Name: string; const Data: RawByteString = ''; Timeout: Integer = 0;
      Progress: TModuleProgress = nil; Source: TModuleSource = nil; SourceSize: Int64 = 0;
      const Caller: string = ''): RawByteString;
    { Starts the machines of the new version, and only then sends new calls to them. Calls
      that are running end on the old version. If the new version does not start, there is
      an exception, and the old one goes on. What a machine has in its memory does not move
      to the new one. The same folder with other Changes is fine. A module with functions of
      another declaration is refused with EModuleOther: the callers would misread its answers. }
    procedure HotSwap(const Folder: string; const Changes: string = '');
    function Status: TPoolStatus;
    { Milliseconds that machines beyond the setting warm stay without work }
    property Linger: Integer read FLinger write FLinger;
  end;

{ Raises EModuleOther if the declarations of two modules differ. Before and After are what
  InterfacesOf says. }
procedure CheckInterfaces(const Name, Before, After: string);

implementation

uses
  BaseUnix, Misihi.Callbacks;

const
  StartTime = 10000;

type
  TIdle = class
    Machine: TMachine;
    Since: QWord;
  end;

  TKeeper = class(TThread)
  private
    FPool: TModulePool;
  protected
    procedure Execute; override;
  end;

var
  Copies: LongInt;

function Left(Limit: QWord): Integer;
var
  Time: QWord;
begin
  Time := GetTickCount64;
  if Time >= Limit then
    Result := 0
  else
    Result := Limit - Time;
end;

procedure CheckInterfaces(const Name, Before, After: string);

  { Without the hashes, for people }
  function Names(const Text: string): string;
  var
    Part: string;
  begin
    Result := '';
    for Part in Text.Split([';']) do
      if Part <> '' then
        Result := Result + ', ' + Copy(Part, 1, Pos(':', Part) - 1);
    Result := Copy(Result, 3, MaxInt);
    if Result = '' then
      Result := 'no declaration';
  end;

begin
  if Before = After then Exit;
  raise EModuleOther.CreateFmt('The new module %s has another declaration (%s) than the one that runs (%s). ' +
    'Build the applications that call it again, and deploy them with it.', [Name, Names(After), Names(Before)]);
end;

{ TKeeper }

procedure TKeeper.Execute;
begin
  while not Terminated do
  begin
    FPool.FKick.WaitFor(1000);
    if Terminated then Exit;
    try
      FPool.DropUnused;
      FPool.Fill;
    except
      { It tries again after a second. }
      on E: Exception do
      begin
        FPool.FLock.Enter;
        FPool.FError := E.Message;
        FPool.FLock.Leave;
      end;
    end;
  end;
end;

{ TPoolVersion }

constructor TPoolVersion.Create(const ASettings: TModuleSettings);
var
  Name: string;
  Data: RawByteString;
begin
  inherited Create;
  Settings := ASettings;
  Idle := TList.Create;
  Name := GetTempDir(False) + Format('misihi-pool-%d-%d', [GetProcessID,
    InterlockedIncrement(Copies)]);
  { It must not be there: another user could have made it. }
  if FpMkdir(Name, &700) <> 0 then
    raise EModule.CreateFmt('The directory %s cannot be made: %s',
      [Name, SysErrorMessage(fpGetErrno)]);
  Directory := Name;
  FileName := Directory + '/module';
  Data := LoadBytes(Settings.FileName);
  Interfaces := InterfacesOf(Data);
  Callbacks := CallbacksOf(Data);
  SaveBytes(FileName, Data);
end;

destructor TPoolVersion.Destroy;
var
  I: Integer;
begin
  if Idle <> nil then
    for I := 0 to Idle.Count - 1 do
    begin
      TIdle(Idle[I]).Machine.Free;
      TIdle(Idle[I]).Free;
    end;
  Idle.Free;
  if Directory <> '' then
  begin
    DeleteFile(FileName);
    RemoveDir(Directory);
  end;
  inherited Destroy;
end;

procedure AddIdle(Version: TPoolVersion; Machine: TMachine);
var
  Item: TIdle;
begin
  Item := TIdle.Create;
  Item.Machine := Machine;
  Item.Since := GetTickCount64;
  Version.Idle.Add(Item);
end;

function TakeIdle(Version: TPoolVersion; Index: Integer): TMachine;
var
  Item: TIdle;
begin
  Item := TIdle(Version.Idle[Index]);
  Version.Idle.Delete(Index);
  Result := Item.Machine;
  Item.Free;
end;

{ TModulePool }

constructor TModulePool.Create(const Folder, Changes: string);
begin
  inherited Create;
  FLinger := 30000;
  FLock := TCriticalSection.Create;
  FSwapping := TCriticalSection.Create;
  FWaiting := TList.Create;
  FKick := TEvent.Create(nil, False, False, '');
  HotSwap(Folder, Changes);
  FKeeper := TKeeper.Create(True);
  TKeeper(FKeeper).FPool := Self;
  FKeeper.Start;
end;

destructor TModulePool.Destroy;
begin
  if FKeeper <> nil then
  begin
    FKeeper.Terminate;
    FKick.SetEvent;
    FKeeper.WaitFor;
    FKeeper.Free;
  end;
  FCurrent.Free;
  FKick.Free;
  FWaiting.Free;
  FSwapping.Free;
  FLock.Free;
  inherited Destroy;
end;

{ A machine that has booted, and has what module.json promises }
function TModulePool.Start(Version: TPoolVersion; Limit: QWord): TMachine;
var
  Names, Name: string;
begin
  Result := TMachine.Create(Version.FileName, Version.Settings.Memory,
    Version.Settings.Accelerator, Left(Limit));
  try
    Names := #10 + Result.Call('misihi.functions', '', Left(Limit)) + #10;
    for Name in Version.Settings.Functions do
      if Pos(#10 + Name + #10, Names) = 0 then
        raise EModule.CreateFmt('The module %s %s has no function %s.',
          [Version.Settings.Name, Version.Settings.Version, Name]);
    if Version.Settings.Check <> '' then
      Result.Call(Version.Settings.Check, '', Left(Limit));
    { The setting calls is about those of the program. With 1, a new machine would otherwise be
      used up before anybody has called it, and be replaced again and again. }
    Result.ResetCalls;
  except
    Result.Free;
    raise;
  end;
end;

{ The callers have FLock. The one that wakes up looks again for a machine. }
procedure TModulePool.WakeOne;
begin
  if FWaiting.Count = 0 then Exit;
  TEvent(FWaiting[0]).SetEvent;
  FWaiting.Delete(0);
end;

function TModulePool.Take(Limit: QWord; out Version: TPoolVersion): TMachine;
var
  Event: TEvent;
  Starts: Boolean;
begin
  Event := nil;
  try
    while True do
    begin
      Starts := False;
      Result := nil;
      FLock.Enter;
      try
        { Not there if it was woken }
        if Event <> nil then
          FWaiting.Remove(Event);
        Version := FCurrent;
        if Left(Limit) = 0 then
        begin
          { It may have been woken for a machine that another one can still use. }
          WakeOne;
          raise EModuleBusy.CreateFmt('No machine of %s was free in time.', [Version.Settings.Name]);
        end;
        if Version.Idle.Count > 0 then
          Result := TakeIdle(Version, Version.Idle.Count - 1)
        else if Version.Count < Version.Settings.Max then
        begin
          Starts := True;
          Inc(Version.Count);
        end
        else if Event = nil then
        begin
          Event := TEvent.Create(nil, False, False, '');
          FWaiting.Add(Event);
        end
        else
          { It has waited already. }
          FWaiting.Insert(0, Event);
      finally
        FLock.Leave;
      end;
      if Result <> nil then
      begin
        if Result.Running then Exit;
        Drop(Version, Result);
      end
      else if Starts then
        try
          Result := Start(Version, Limit);
          Exit;
        except
          on E: Exception do
          begin
            Drop(Version, nil);
            if E is EModuleTimeout then
              raise EModuleBusy.CreateFmt('No machine of %s started in time.',
                [Version.Settings.Name]);
            raise;
          end;
        end
      else
        Event.WaitFor(Left(Limit));
    end;
  finally
    Event.Free;
  end;
end;

{ It has ended its work, and can do more. }
procedure TModulePool.Give(Version: TPoolVersion; Machine: TMachine);
var
  Keep: Boolean;
begin
  FLock.Enter;
  Keep := (Version = FCurrent) and
    ((Version.Settings.Calls = 0) or (Machine.Calls < Version.Settings.Calls));
  if Keep then
  begin
    AddIdle(Version, Machine);
    WakeOne;
  end;
  FLock.Leave;
  if not Keep then
    Drop(Version, Machine);
end;

{ Machine may be nil: it did not start. }
procedure TModulePool.Drop(Version: TPoolVersion; Machine: TMachine);
var
  Last: Boolean;
begin
  { First, so that there are never more than the setting max }
  Machine.Free;
  FLock.Enter;
  Dec(Version.Count);
  Last := (Version <> FCurrent) and (Version.Count = 0);
  WakeOne;
  FLock.Leave;
  if Last then
    Version.Free;
  FKick.SetEvent;
end;

{ Machines that ended without a call, and those beyond warm }
procedure TModulePool.DropUnused;
var
  Version: TPoolVersion;
  Unused: TList;
  Item: TIdle;
  I, Extra: Integer;
begin
  Unused := TList.Create;
  try
    FLock.Enter;
    Version := FCurrent;
    Extra := Version.Count - Version.Settings.Warm;
    I := 0;
    while I < Version.Idle.Count do
    begin
      Item := TIdle(Version.Idle[I]);
      if not Item.Machine.Running or
        ((Extra > 0) and (GetTickCount64 - Item.Since >= QWord(FLinger))) then
      begin
        Unused.Add(TakeIdle(Version, I));
        Dec(Extra);
      end
      else
        Inc(I);
    end;
    FLock.Leave;
    { Each of them still counts, so the version stays until the last one. }
    for I := 0 to Unused.Count - 1 do
      Drop(Version, TMachine(Unused[I]));
  finally
    Unused.Free;
  end;
end;

procedure TModulePool.Fill;
var
  Version: TPoolVersion;
  Machine: TMachine;
begin
  while not TKeeper(FKeeper).Terminated do
  begin
    FLock.Enter;
    Version := FCurrent;
    if Version.Count >= Version.Settings.Warm then
    begin
      FLock.Leave;
      Exit;
    end;
    Inc(Version.Count);
    FLock.Leave;
    try
      Machine := Start(Version, GetTickCount64 + StartTime);
    except
      { Not Drop: its kick would try again at once. }
      FLock.Enter;
      Dec(Version.Count);
      if (Version = FCurrent) or (Version.Count > 0) then
        Version := nil;
      WakeOne;
      FLock.Leave;
      Version.Free;
      raise;
    end;
    FLock.Enter;
    FError := '';
    FLock.Leave;
    Give(Version, Machine);
  end;
end;

procedure TModulePool.HotSwap(const Folder, Changes: string);
var
  Version, Old: TPoolVersion;
  Unused: TList;
  I: Integer;
begin
  Unused := TList.Create;
  FSwapping.Enter;
  try
    Version := TPoolVersion.Create(LoadModule(Folder, Changes));
    try
      { Nobody else changes FCurrent. }
      if FCurrent <> nil then
        CheckInterfaces(Version.Settings.Name, FCurrent.Interfaces, Version.Interfaces);
      CheckCallbacks(Version.Settings.Name, Version.Settings.Callbacks, Version.Callbacks);
      { One even if warm is 0, to see that the version works }
      repeat
        AddIdle(Version, Start(Version, GetTickCount64 + StartTime));
        Inc(Version.Count);
      until Version.Count >= Version.Settings.Warm;
    except
      Version.Free;
      raise;
    end;
    FLock.Enter;
    Old := FCurrent;
    FCurrent := Version;
    FError := '';
    if Old <> nil then
      while Old.Idle.Count > 0 do
        Unused.Add(TakeIdle(Old, 0));
    while FWaiting.Count > 0 do
      WakeOne;
    FLock.Leave;
    for I := 0 to Unused.Count - 1 do
      Drop(Old, TMachine(Unused[I]));
  finally
    FSwapping.Leave;
    Unused.Free;
  end;
end;

function TModulePool.Call(const Name: string; const Data: RawByteString; Timeout: Integer;
  Progress: TModuleProgress; Source: TModuleSource; SourceSize: Int64; const Caller: string): RawByteString;
var
  Session: TCallbackSession;
  Callback: TModuleCallback;
  Version: TPoolVersion;
  Machine: TMachine;
  Limit: QWord;
begin
  FLock.Enter;
  if (Timeout <= 0) or (Timeout > FCurrent.Settings.Timeout) then
    Timeout := FCurrent.Settings.Timeout;
  FLock.Leave;
  Limit := GetTickCount64 + QWord(Timeout);
  Machine := Take(Limit, Version);
  Session := nil;
  Callback := nil;
  try
    if not Version.Settings.Provides(Name) then
      raise EModuleFailed.CreateFmt('The module %s %s has no function %s.',
        [Version.Settings.Name, Version.Settings.Version, Name]);
    if Length(Version.Settings.Callbacks) > 0 then
    begin
      Session := TCallbackSession.Create(Version.Settings.Name, Name, Caller, Version.Settings.Callbacks);
      Callback := Session.Run;
    end;
    try
      Result := Machine.Call(Name, Data, Left(Limit), Progress, Source, SourceSize, Callback);
    finally
      Session.Free;
    end;
  except
    on E: Exception do
    begin
      { After any other error the channel may be in the middle of a message. }
      if E is EModuleFailed then
        Give(Version, Machine)
      else
        Drop(Version, Machine);
      raise;
    end;
  end;
  Give(Version, Machine);
end;

function TModulePool.Status: TPoolStatus;
begin
  FLock.Enter;
  Result.Version := FCurrent.Settings.Version;
  Result.Idle := FCurrent.Idle.Count;
  Result.Busy := FCurrent.Count - FCurrent.Idle.Count;
  Result.Waiting := FWaiting.Count;
  Result.Error := FError;
  FLock.Leave;
end;

end.
