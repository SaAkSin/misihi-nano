{ Functions of this program that its modules may call while they work, such as a query of a
  database that only this computer can reach.

    RegisterCallback('orders.find', FindOrders);

  A module calls it with HostCall('orders.find', Data), and only if its module.json lists the
  name. The function runs in this program, outside of the machine, so it gets the least that does
  the work: a query with a name and a customer, and never a text with SQL. For functions with
  types, Misihi.Stubs makes the units on both sides from a declaration such as OrdersHostApi.pas.

  Every call goes through TCallbackSession.Run, whether it is allowed or not. So the checks and
  the record of what happened cannot be forgotten, and an interceptor sees all calls.

  Any number of threads may call. A function runs in a thread of its own, because nothing else
  can end the wait for one that hangs. The program needs cthreads as its first unit. }
unit Misihi.Callbacks;

interface

uses
  SysUtils, Classes, SyncObjs, Misihi.Machine;

const
  { Milliseconds for a call, and how many may run at the same time }
  CallbackTimeout = 5000;
  CallbackMax = 16;

type
  { For the module: its text goes there. Of any other exception the module only hears that the
    callback has failed, as the text may have names of servers or parts of data. }
  ECallback = class(Exception);

  TCallbackFunction = function(const Data: RawByteString): RawByteString;

  { What this program knows about a call. Nothing but Callback and Token comes from the module,
    which could be in the hands of the data that it works on. }
  TCallbackContext = record
    { The name of the callback }
    Callback: string;
    { The number that the module has given to this call. The answer goes back with it. }
    Token: QWord;
    { The module that calls, as module.json names it, and its function that runs }
    Module, Func: string;
    { The program on another computer that has called the module, as Misihi.Server knows it. ''
      for this program itself }
    Caller: string;
    { How many modules are in the chain of calls. Always 1, as modules do not call each other yet }
    Depth: Integer;
    { GetTickCount64 at the end of the time }
    Limit: QWord;
    { The milliseconds that are left, such as for the timeout of a query }
    function Left: Integer;
  end;

  { Sees all calls. Both methods come in the thread that has called the module, in several of
    them at the same time. }
  TCallbackInterceptor = class
  public
    { Before the function runs. An exception refuses the call, and goes to the module like one of the
      function. Only for calls that are allowed }
    procedure Before(const Context: TCallbackContext; const Data: RawByteString); virtual;
    { After each call, also one that was refused. Error is '' for a success, or else the whole
      reason, which the module may not have seen. Size is that of the answer. }
    procedure After(const Context: TCallbackContext; Milliseconds, Size: Int64; const Error: string); virtual;
  end;

  { Writes a line for each call, without any data }
  TCallbackLog = class(TCallbackInterceptor)
  protected
    procedure Write(const Line: string); virtual;
  public
    procedure After(const Context: TCallbackContext; Milliseconds, Size: Int64; const Error: string); override;
  end;

  { The callbacks for one call of a module. Only the pool uses it. }
  TCallbackSession = class
  private
    FContext: TCallbackContext;
    FAllowed: TArray<string>;
  public
    constructor Create(const Module, Func, Caller: string; const Allowed: TArray<string>);
    { A TModuleCallback }
    function Run(const Name: string; Token: QWord; const Data: RawByteString; Limit: QWord;
      out Answer: RawByteString): Boolean;
  end;

{ Before the first call of a module that needs it. A name is there only once. }
procedure RegisterCallback(const Name: string; Func: TCallbackFunction; Timeout: Integer = CallbackTimeout;
  Max: Integer = CallbackMax);
{ For the units that Misihi.Stubs makes: which declaration the functions have }
procedure RegisterCallbackInterface(const Mark: string);
{ For a callback that a made unit has registered }
procedure LimitCallback(const Name: string; Timeout: Integer; Max: Integer = CallbackMax);
function HasCallback(const Name: string): Boolean;

{ The program keeps the object, and frees it after RemoveCallbackInterceptor when no module works.
  After comes in the opposite order. }
procedure AddCallbackInterceptor(Interceptor: TCallbackInterceptor);
procedure RemoveCallbackInterceptor(Interceptor: TCallbackInterceptor);

{ In a callback: the call that it works for. Raises ECallback anywhere else }
function CurrentCallback: TCallbackContext;

{ Raises EModule if this program does not have all that a module needs. Marks is what CallbacksOf
  in Misihi.Image says. }
procedure CheckCallbacks(const Module: string; const Names: TArray<string>; const Marks: string);

implementation

uses
  Misihi.Data;

const
  { An answer has to fit into the memory of the module, together with everything else. }
  MaxAnswer = 16 * 1024 * 1024;

type
  TItem = class
    Func: TCallbackFunction;
    Timeout, Max: Integer;
    { Also those that nobody waits for any more }
    Running: Integer;
  end;

  { What the thread of a call and the one that waits for it share. The last one frees it. }
  TJob = class
    Users: LongInt;
    Item: TItem;
    Context: TCallbackContext;
    Data, Answer: RawByteString;
    { Error is for the program and Told for the module. }
    Error, Told: string;
    Done: TEvent;
    constructor Create;
    destructor Destroy; override;
    procedure Leave;
  end;

  TWorker = class(TThread)
  private
    FJob: TJob;
  protected
    procedure Execute; override;
  public
    constructor Create(Job: TJob);
  end;

  PCallbackContext = ^TCallbackContext;

var
  Lock, LogLock: TCriticalSection;
  { Name, with a TItem }
  Items: TStringList;
  { IOrders=0123456789abcdef }
  Interfaces: TStringList;
  Interceptors: TArray<TCallbackInterceptor>;

threadvar
  Running: PCallbackContext;

function LeftOf(Limit: QWord): Integer;
var
  Time: QWord;
begin
  Time := GetTickCount64;
  if Time >= Limit then
    Result := 0
  else
    Result := Limit - Time;
end;

function TCallbackContext.Left: Integer;
begin
  Result := LeftOf(Limit);
end;

{ What the module may know about an exception }
function Harmless(E: Exception; const Name: string): string;
begin
  if (E is ECallback) or (E is EModuleData) then
    Result := E.Message
  else
    Result := Format('The callback %s has failed.', [Name]);
end;

{ The registry }

procedure CheckLimits(const Name: string; Timeout, Max: Integer);
begin
  if (Timeout < 1) or (Max < 1) then
    raise EModule.CreateFmt('The callback %s needs a time and a number of calls above 0.', [Name]);
end;

procedure RegisterCallback(const Name: string; Func: TCallbackFunction; Timeout, Max: Integer);
var
  Item: TItem;
begin
  if (Name = '') or (Length(Name) > 255) then
    raise EModule.Create('The name of a callback has 1 to 255 bytes.');
  if not Assigned(Func) then
    raise EModule.CreateFmt('The callback %s has no function.', [Name]);
  CheckLimits(Name, Timeout, Max);
  Lock.Enter;
  try
    if Items.IndexOf(Name) >= 0 then
      raise EModule.CreateFmt('The callback %s is there already.', [Name]);
    Item := TItem.Create;
    Item.Func := Func;
    Item.Timeout := Timeout;
    Item.Max := Max;
    Items.AddObject(Name, Item);
  finally
    Lock.Leave;
  end;
end;

procedure LimitCallback(const Name: string; Timeout, Max: Integer);
var
  I: Integer;
begin
  CheckLimits(Name, Timeout, Max);
  Lock.Enter;
  try
    I := Items.IndexOf(Name);
    if I < 0 then
      raise EModule.CreateFmt('There is no callback %s.', [Name]);
    TItem(Items.Objects[I]).Timeout := Timeout;
    TItem(Items.Objects[I]).Max := Max;
  finally
    Lock.Leave;
  end;
end;

function HasCallback(const Name: string): Boolean;
begin
  Lock.Enter;
  Result := Items.IndexOf(Name) >= 0;
  Lock.Leave;
end;

{ misihi.interface=IOrders:0123456789abcdef; or without what is before the name. '' at the end }
function NextMark(var Marks: string; out Name, Identity: string): Boolean;
var
  I: Integer;
  Mark: string;
begin
  I := Pos(';', Marks);
  Result := I > 0;
  if not Result then Exit;
  Mark := Copy(Marks, 1, I - 1);
  Delete(Marks, 1, I);
  Delete(Mark, 1, Pos('=', Mark));
  I := Pos(':', Mark);
  Name := Copy(Mark, 1, I - 1);
  Identity := Copy(Mark, I + 1, MaxInt);
end;

procedure RegisterCallbackInterface(const Mark: string);
var
  Text, Name, Identity: string;
begin
  Text := Mark;
  if not NextMark(Text, Name, Identity) then Exit;
  Lock.Enter;
  Interfaces.Values[Name] := Identity;
  Lock.Leave;
end;

procedure CheckCallbacks(const Module: string; const Names: TArray<string>; const Marks: string);
var
  Text, Name, Identity, Here: string;
begin
  for Name in Names do
    if not HasCallback(Name) then
      raise EModule.CreateFmt('The module %s needs the callback %s, which this program does not register.',
        [Module, Name]);
  Text := Marks;
  while NextMark(Text, Name, Identity) do
  begin
    Lock.Enter;
    Here := Interfaces.Values[Name];
    Lock.Leave;
    if (Here <> '') and (Here <> Identity) then
      raise EModule.CreateFmt('The module %s was built for another declaration of the callbacks %s than this program. ' +
        'Build both again.', [Module, Name]);
  end;
end;

{ Interceptors }

procedure TCallbackInterceptor.Before(const Context: TCallbackContext; const Data: RawByteString);
begin
end;

procedure TCallbackInterceptor.After(const Context: TCallbackContext; Milliseconds, Size: Int64; const Error: string);
begin
end;

{ The array is never changed, but replaced: a call works with the one that it has got. }
procedure AddCallbackInterceptor(Interceptor: TCallbackInterceptor);
begin
  Lock.Enter;
  Interceptors := Concat(Interceptors, [Interceptor]);
  Lock.Leave;
end;

procedure RemoveCallbackInterceptor(Interceptor: TCallbackInterceptor);
var
  Others: TArray<TCallbackInterceptor>;
  Item: TCallbackInterceptor;
begin
  Others := nil;
  Lock.Enter;
  for Item in Interceptors do
    if Item <> Interceptor then
      Others := Concat(Others, [Item]);
  Interceptors := Others;
  Lock.Leave;
end;

procedure TCallbackLog.After(const Context: TCallbackContext; Milliseconds, Size: Int64; const Error: string);
var
  Line: string;
  I: Integer;
begin
  Line := Format('Callback %s #%d from %s %s', [Context.Callback, Context.Token, Context.Module, Context.Func]);
  if Context.Caller <> '' then
    Line := Line + ' for ' + Context.Caller;
  if Error = '' then
    Line := Line + Format(': %d ms, %d bytes', [Milliseconds, Size])
  else
    Line := Line + Format(': %d ms, failed: %s', [Milliseconds, Error]);
  { A module chooses names, but may not write lines of its own. }
  for I := 1 to Length(Line) do
    if Line[I] in [#0..#31, #127] then
      Line[I] := ' ';
  Write(Line);
end;

procedure TCallbackLog.Write(const Line: string);
begin
  LogLock.Enter;
  try
    WriteLn(Line);
    Flush(Output);
  finally
    LogLock.Leave;
  end;
end;

{ TJob }

constructor TJob.Create;
begin
  Users := 1;
  Done := TEvent.Create(nil, True, False, '');
end;

destructor TJob.Destroy;
begin
  Done.Free;
  inherited Destroy;
end;

procedure TJob.Leave;
begin
  if InterlockedDecrement(Users) = 0 then
    Free;
end;

{ TWorker }

constructor TWorker.Create(Job: TJob);
begin
  FJob := Job;
  FreeOnTerminate := True;
  inherited Create(False);
end;

procedure TWorker.Execute;
begin
  Running := @FJob.Context;
  try
    FJob.Answer := FJob.Item.Func(FJob.Data);
    if Length(FJob.Answer) > MaxAnswer then
      raise ECallback.CreateFmt('The answer of the callback %s is larger than %d MB. Ask for less.',
        [FJob.Context.Callback, MaxAnswer div (1024 * 1024)]);
  except
    on E: Exception do
    begin
      FJob.Error := E.ClassName + ': ' + E.Message;
      FJob.Told := Harmless(E, FJob.Context.Callback);
    end;
  end;
  Running := nil;
  Lock.Enter;
  Dec(FJob.Item.Running);
  Lock.Leave;
  FJob.Done.SetEvent;
  FJob.Leave;
end;

function CurrentCallback: TCallbackContext;
begin
  if Running = nil then
    raise ECallback.Create('No callback runs in this thread.');
  Result := Running^;
end;

{ TCallbackSession }

constructor TCallbackSession.Create(const Module, Func, Caller: string; const Allowed: TArray<string>);
begin
  inherited Create;
  FContext := Default(TCallbackContext);
  FContext.Module := Module;
  FContext.Func := Func;
  FContext.Caller := Caller;
  FContext.Depth := 1;
  FAllowed := Allowed;
end;

function TCallbackSession.Run(const Name: string; Token: QWord; const Data: RawByteString; Limit: QWord;
  out Answer: RawByteString): Boolean;
var
  Context: TCallbackContext;
  Chain: TArray<TCallbackInterceptor>;
  Error, Told: string;
  Since: QWord;
  I: Integer;

  function IsAllowed: Boolean;
  var
    Item: string;
  begin
    for Item in FAllowed do
      if Item = Name then Exit(True);
    Result := False;
  end;

  { Takes a place among those that may run }
  function Take: TItem;
  begin
    Lock.Enter;
    try
      Result := nil;
      if Items.IndexOf(Name) >= 0 then
        Result := TItem(Items.Objects[Items.IndexOf(Name)]);
      if Result = nil then
        raise ECallback.CreateFmt('There is no callback %s.', [Name]);
      if Result.Running >= Result.Max then
        raise ECallback.CreateFmt('The callback %s is busy.', [Name]);
      if GetTickCount64 + QWord(Result.Timeout) < Context.Limit then
        Context.Limit := GetTickCount64 + QWord(Result.Timeout);
      Inc(Result.Running);
    finally
      Lock.Leave;
    end;
  end;

  procedure Give(Item: TItem);
  begin
    Lock.Enter;
    Dec(Item.Running);
    Lock.Leave;
  end;

  procedure Work;
  var
    Item: TItem;
    Job: TJob;
    Interceptor: TCallbackInterceptor;
  begin
    { The same answer for one that is not registered, so that nobody can look for them }
    if not IsAllowed then
      raise ECallback.CreateFmt('There is no callback %s for this module.', [Name]);
    Item := Take;
    Job := nil;
    try
      for Interceptor in Chain do
        Interceptor.Before(Context, Data);
      Job := TJob.Create;
      Job.Item := Item;
      Job.Context := Context;
      Job.Data := Data;
      Job.Users := 2;
      TWorker.Create(Job);
    except
      { No thread }
      Job.Free;
      Give(Item);
      raise;
    end;
    try
      if Job.Done.WaitFor(Context.Left) <> wrSignaled then
        { It still counts for Max until it ends. }
        raise ECallback.CreateFmt('The callback %s took too long.', [Name]);
      Error := Job.Error;
      Told := Job.Told;
      if Error = '' then
        Answer := Job.Answer;
    finally
      Job.Leave;
    end;
  end;

begin
  Answer := '';
  Error := '';
  Told := '';
  Since := GetTickCount64;
  Context := FContext;
  Context.Callback := Name;
  Context.Token := Token;
  Context.Limit := Limit;
  Lock.Enter;
  Chain := Interceptors;
  Lock.Leave;
  try
    Work;
  except
    on E: Exception do
    begin
      Error := E.ClassName + ': ' + E.Message;
      Told := Harmless(E, Name);
    end;
  end;
  Result := Error = '';
  for I := High(Chain) downto 0 do
    try
      Chain[I].After(Context, GetTickCount64 - Since, Length(Answer), Error);
    except
      { A record that cannot be written changes nothing for the call. }
    end;
  if not Result then
    Answer := Told;
end;

initialization
  Lock := TCriticalSection.Create;
  LogLock := TCriticalSection.Create;
  Items := TStringList.Create;
  Items.CaseSensitive := True;
  Items.OwnsObjects := True;
  Interfaces := TStringList.Create;

finalization
  { They stay: a callback that hangs may end at this moment. }
end.
