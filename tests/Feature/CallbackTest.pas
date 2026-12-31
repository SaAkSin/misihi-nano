{ Modules that call functions of this program. Uses build/modules/Report, which asks a database, and
  build/modules/Album, which calls any name. scripts/build.sh has to make them first. }
unit CallbackTest;

interface

uses
  BaseUnix, SysUtils, Classes, SyncObjs, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Pool, Misihi.Callbacks,
  Misihi.Modules, Misihi.Server, Misihi.Remote, Misihi.Tls, ReportApi, OrdersHostApi, OrdersHostServe, OrdersDb;

type
  { Remembers the last call, and refuses those with the data 'stop' }
  TWatch = class(TCallbackInterceptor)
  public
    Last: TCallbackContext;
    Error: string;
    Count: LongInt;
    procedure Before(const Context: TCallbackContext; const Data: RawByteString); override;
    procedure After(const Context: TCallbackContext; Milliseconds, Size: Int64; const Error: string); override;
  end;

  TCallbackTest = class(TTestCase)
  private
    FFolder: string;
    FPool: TModulePool;
    FWatch: TWatch;
    { A folder with a module, and a pool of it }
    procedure Module(const Name, Callbacks: string; const Settings: string = '{}');
    procedure Start(const Name, Callbacks: string; const Settings: string = '{}');
    { What Report says about a customer, as it goes through the channel }
    function Total(Customer: Integer): TReport;
    function Ask(const Name: string; const Data: string = ''): string;
    procedure Refused(const Callbacks, Reason: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestQuery;
    procedure TestQueryOnArm64;
    procedure TestValuesAreChecked;
    procedure TestReasonsStayHere;
    procedure TestOnlyWhatTheModuleLists;
    procedure TestSeveralInOneCall;
    procedure TestNoCallbacks;
    procedure TestMissingCallback;
    procedure TestOtherDeclaration;
    procedure TestOldModule;
    procedure TestTimeLimit;
    procedure TestTimeOfTheCall;
    procedure TestInterceptorRefuses;
    procedure TestSizes;
    procedure TestManyThreads;
    procedure TestFromAnotherComputer;
    procedure TestRegister;
  end;

implementation

uses
  Misihi.Data, Misihi.Stubs;

type
  TCaller = class(TThread)
  private
    FTest: TCallbackTest;
    FNumber: Integer;
  protected
    procedure Execute; override;
  public
    Error: string;
  end;

{ The callbacks }

function Upper(const Data: RawByteString): RawByteString;
begin
  Result := UpperCase(Data);
end;

function Slow(const Data: RawByteString): RawByteString;
begin
  Sleep(StrToInt(Data));
  Result := 'slept';
end;

{ A driver of a database might say this. }
function Broken(const Data: RawByteString): RawByteString;
begin
  raise EConvertError.Create('Password secret is wrong at db.local');
end;

function Much(const Data: RawByteString): RawByteString;
begin
  Result := StringOfChar('y', Length(Data) * 20);
end;

function Who(const Data: RawByteString): RawByteString;
var
  Context: TCallbackContext;
begin
  Context := CurrentCallback;
  Result := Format('%s %s %s %s %d %s', [Context.Callback, Context.Module, Context.Func, Context.Caller, Context.Depth,
    BoolToStr((Context.Left > 0) and (Context.Left <= 5000), True)]);
end;

procedure TWatch.Before(const Context: TCallbackContext; const Data: RawByteString);
begin
  if Data = 'stop' then
    raise ECallback.Create('Not today.');
end;

procedure TWatch.After(const Context: TCallbackContext; Milliseconds, Size: Int64; const Error: string);
begin
  InterlockedIncrement(Count);
  if Count > 100 then Exit;
  Last := Context;
  Self.Error := Error;
end;

procedure TCaller.Execute;
var
  I: Integer;
  Data: string;
begin
  try
    for I := 1 to 50 do
    begin
      Data := Format('a%d-%d', [FNumber, I]);
      if FTest.Ask('test.upper', Data) <> UpperCase(Data) then
        raise Exception.Create('Another answer than for ' + Data);
    end;
  except
    on E: Exception do Error := E.Message;
  end;
end;

{ TCallbackTest }

procedure TCallbackTest.SetUp;
begin
  FFolder := GetTempDir(False) + Format('misihi-callback-%d/', [GetProcessID]);
  ForceDirectories(FFolder);
  FWatch := TWatch.Create;
  AddCallbackInterceptor(FWatch);
  if HasCallback('IOrders.Find') then Exit;
  ProvideOrders(TOrdersDb.Create(FFolder + 'orders.sqlite'));
  RegisterCallback('test.upper', Upper);
  RegisterCallback('test.slow', Slow, 300, 2);
  RegisterCallback('test.broken', Broken);
  RegisterCallback('test.much', Much);
  RegisterCallback('test.who', Who);
end;

procedure TCallbackTest.TearDown;
var
  Name: string;
begin
  FreeAndNil(FPool);
  RemoveCallbackInterceptor(FWatch);
  FreeAndNil(FWatch);
  for Name in ['Report', 'Report.img', 'Album', 'Album.img', 'module.json'] do
    DeleteFile(FFolder + 'one/' + Name);
  DeleteFile(FFolder + 'modules.json');
  DeleteFile(FFolder + 'orders.sqlite');
  RemoveDir(FFolder + 'one');
  RemoveDir(FFolder);
end;

procedure TCallbackTest.Module(const Name, Callbacks, Settings: string);
var
  Files, Functions: string;
begin
  ForceDirectories(FFolder + 'one');
  Files := '';
  if FileExists('build/modules/' + Name + '/' + Name) then
  begin
    SaveBytes(FFolder + 'one/' + Name, LoadBytes('build/modules/' + Name + '/' + Name));
    Files := '"x86_64": "' + Name + '"';
  end;
  if FileExists('build/modules/' + Name + '/' + Name + '.img') then
  begin
    SaveBytes(FFolder + 'one/' + Name + '.img', LoadBytes('build/modules/' + Name + '/' + Name + '.img'));
    if Files <> '' then
      Files := Files + ', ';
    Files := Files + '"aarch64": "' + Name + '.img"';
  end;
  Functions := '"IReport.Total"';
  if Name = 'Album' then
    Functions := '"echo", "ask", "askmuch"';
  SaveBytes(FFolder + 'one/module.json', Format('{"name": "%s", "version": "1", "files": {%s}, "functions": [%s]%s}',
    [LowerCase(Name), Files, Functions, Callbacks]));
end;

procedure TCallbackTest.Start(const Name, Callbacks, Settings: string);
begin
  FreeAndNil(FPool);
  Module(Name, ', "callbacks": [' + Callbacks + ']');
  FPool := TModulePool.Create(FFolder + 'one', Settings);
end;

function TCallbackTest.Ask(const Name, Data: string): string;
begin
  Result := FPool.Call('ask', Name + #9 + Data);
end;

function TCallbackTest.Total(Customer: Integer): TReport;
var
  Declaration: TDeclaration;
  Writer: TDataWriter;
  Reader: TDataReader;
begin
  Declaration := TDeclaration.Create('ReportApi.pas', LoadBytes('examples/Report/ReportApi.pas'));
  try
    Writer.Start(StrToQWord('$' + Declaration[0].Identity));
  finally
    Declaration.Free;
  end;
  Writer.PutLong(LongWord(Customer));
  Reader.Start(FPool.Call('IReport.Total', Writer.Take));
  Result.Count := Reader.GetLong;
  Result.Sum := Reader.GetCurrency;
  Result.Largest := Reader.GetCurrency;
  Reader.Done;
end;

procedure TCallbackTest.TestQuery;
var
  Answer: TReport;
begin
  MakeSample(FFolder + 'orders.sqlite');
  Start('Report', '"IOrders.Find"');
  Answer := Total(17);
  CheckEquals(3, Answer.Count);
  Check(Answer.Sum = 493.25, CurrToStr(Answer.Sum));
  Check(Answer.Largest = 450.75, CurrToStr(Answer.Largest));
  CheckEquals('IOrders.Find', FWatch.Last.Callback);
  CheckEquals('report', FWatch.Last.Module);
  CheckEquals('IReport.Total', FWatch.Last.Func);
  CheckEquals('', FWatch.Error);
  CheckEquals(0, Total(99).Count, 'a customer without orders');
end;

procedure TCallbackTest.TestQueryOnArm64;
begin
  if not FileExists('build/modules/Report/Report.img') then Exit;
  MakeSample(FFolder + 'orders.sqlite');
  Module('Report', ', "callbacks": ["IOrders.Find"]');
  SaveBytes(FFolder + 'one/module.json', StringReplace(LoadBytes(FFolder + 'one/module.json'), '"x86_64": "Report", ', '', []));
  FPool := TModulePool.Create(FFolder + 'one', '{"timeout": 30000}');
  Check(Total(17).Sum = 493.25);
end;

procedure TCallbackTest.TestValuesAreChecked;
begin
  MakeSample(FFolder + 'orders.sqlite');
  Start('Report', '"IOrders.Find"');
  try
    Total(-1);
    Fail('no exception');
  except
    on E: EModuleFailed do CheckEquals('EHostCall: There is no such customer.', E.Message);
  end;
  CheckEquals(1, Total(18).Count, 'the module goes on');
  { Not what the declaration says }
  Start('Album', '"IOrders.Find"');
  CheckEquals('EHostCall: The', Copy(Ask('IOrders.Find', 'DROP TABLE orders'), 1, 14));
end;

procedure TCallbackTest.TestReasonsStayHere;
begin
  Start('Album', '"test.broken"');
  CheckEquals('EHostCall: The callback test.broken has failed.', Ask('test.broken'));
  CheckEquals('EConvertError: Password secret is wrong at db.local', FWatch.Error);
end;

procedure TCallbackTest.TestOnlyWhatTheModuleLists;
begin
  Start('Album', '"test.who"');
  CheckEquals('EHostCall: There is no callback test.upper for this module.', Ask('test.upper', 'a'));
  CheckEquals('test.upper', FWatch.Last.Callback, 'the refused one is seen as well');
  CheckEquals('EHostCall: There is no callback nothing for this module.', Ask('nothing'));
  CheckEquals('test.who album ask  1 True', Ask('test.who'));
end;

procedure TCallbackTest.TestSeveralInOneCall;
begin
  Start('Album', '"test.upper", "test.broken"');
  CheckEquals('ONE'#10'EHostCall: The callback test.broken has failed.'#10#10'THREE',
    FPool.Call('ask', 'test.upper'#9'one'#10'test.broken'#9#10'test.upper'#9#10'test.upper'#9'three'));
  CheckEquals(4, FWatch.Last.Token, 'each has a number');
  CheckEquals(4, FWatch.Count);
end;

procedure TCallbackTest.TestNoCallbacks;
begin
  Module('Album', '');
  FPool := TModulePool.Create(FFolder + 'one');
  Check(Pos('EHostCall: The host has no callbacks', Ask('test.upper', 'a')) = 1);
  CheckEquals('hello', FPool.Call('echo', 'hello'));
  CheckEquals(0, FWatch.Count);
end;

procedure TCallbackTest.Refused(const Callbacks, Reason: string);
begin
  Module('Album', ', "callbacks": ' + Callbacks);
  try
    FPool.HotSwap(FFolder + 'one');
    Fail('no exception for ' + Callbacks);
  except
    on E: EModule do Check(Pos(Reason, E.Message) > 0, E.Message);
  end;
end;

procedure TCallbackTest.TestMissingCallback;
begin
  Start('Album', '"test.upper"');
  Refused('["test.upper", "test.gone"]', 'needs the callback test.gone');
  Refused('"test.upper"', 'callbacks has to be a list');
  Refused('[1]', 'callbacks has to be a text');
  CheckEquals('A', Ask('test.upper', 'a'), 'the old one goes on');
end;

procedure TCallbackTest.TestOtherDeclaration;
var
  Name: string;
  Data: RawByteString;
  I: Integer;
begin
  Module('Report', ', "callbacks": ["IOrders.Find"]');
  for Name in ['Report', 'Report.img'] do
  begin
    if not FileExists(FFolder + 'one/' + Name) then Continue;
    Data := LoadBytes(FFolder + 'one/' + Name);
    Check(CallbacksOf(Data) <> '', 'the file says what it needs');
    I := Pos(RawByteString('misihi.callback=IOrders:'), Data) + Length('misihi.callback=IOrders:');
    if Data[I] = '0' then
      Data[I] := '1'
    else
      Data[I] := '0';
    SaveBytes(FFolder + 'one/' + Name, Data);
  end;
  try
    FPool := TModulePool.Create(FFolder + 'one');
    Fail('no exception');
  except
    on E: EModule do Check(Pos('another declaration of the callbacks IOrders', E.Message) > 0, E.Message);
  end;
end;

{ One that was built before there were callbacks }
procedure TCallbackTest.TestOldModule;
var
  Name: string;
begin
  Module('Album', ', "callbacks": ["test.upper"]');
  for Name in ['Album', 'Album.img'] do
    if FileExists(FFolder + 'one/' + Name) then
      SaveBytes(FFolder + 'one/' + Name, StringReplace(LoadBytes(FFolder + 'one/' + Name), 'misihi.callbacks', 'misihi.xxxxxxxxx',
        [rfReplaceAll]));
  FPool := TModulePool.Create(FFolder + 'one');
  try
    FPool.Call('echo', 'a');
    Fail('no exception');
  except
    on E: EModuleFailed do Check(Pos('too old for callbacks', E.Message) > 0, E.Message);
  end;
end;

procedure TCallbackTest.TestTimeLimit;
var
  Since: QWord;
  I: Integer;
begin
  Start('Album', '"test.slow"');
  CheckEquals('slept', Ask('test.slow', '10'));
  Since := GetTickCount64;
  for I := 1 to 2 do
    CheckEquals('EHostCall: The callback test.slow took too long.', Ask('test.slow', '1500'));
  Check(GetTickCount64 - Since < 1400, 'nobody waits for the end');
  CheckEquals('EHostCall: The callback test.slow is busy.', Ask('test.slow', '10'), 'they still count');
  Sleep(1800);
  CheckEquals('slept', Ask('test.slow', '10'), 'and end');
end;

{ The time of the callback is part of that of the call. }
procedure TCallbackTest.TestTimeOfTheCall;
begin
  LimitCallback('test.slow', 5000, 2);
  try
    Start('Album', '"test.slow"', '{"timeout": 400}');
    try
      Ask('test.slow', '1000');
      Fail('no exception');
    except
      on E: EModuleTimeout do ;
    end;
    Check(Pos('took too long', FWatch.Error) > 0, FWatch.Error);
    CheckEquals('slept', Ask('test.slow', '1'), 'a new machine');
  finally
    Sleep(1000);
    LimitCallback('test.slow', 300, 2);
  end;
end;

procedure TCallbackTest.TestInterceptorRefuses;
begin
  Start('Album', '"test.upper"');
  CheckEquals('EHostCall: Not today.', Ask('test.upper', 'stop'));
  CheckEquals('ECallback: Not today.', FWatch.Error);
  CheckEquals('GO', Ask('test.upper', 'go'));
end;

procedure TCallbackTest.TestSizes;
begin
  Start('Album', '"test.much"');
  CheckEquals('10485760', FPool.Call('askmuch', '524288'));
  try
    FPool.Call('askmuch', '1048576');
    Fail('no exception');
  except
    on E: EModuleFailed do Check(Pos('larger than 16 MB', E.Message) > 0, E.Message);
  end;
  try
    FPool.Call('askmuch', '1048577');
    Fail('no exception');
  except
    on E: EModuleFailed do Check(Pos('1 MB at most', E.Message) > 0, E.Message);
  end;
  CheckEquals(2, FWatch.Count, 'the last one was not sent');
  CheckEquals('20', FPool.Call('askmuch', '1'));
end;

procedure TCallbackTest.TestManyThreads;
var
  Callers: array[0..7] of TCaller;
  I: Integer;
begin
  Start('Album', '"test.upper"', '{"max": 4, "timeout": 60000}');
  for I := 0 to High(Callers) do
  begin
    Callers[I] := TCaller.Create(True);
    Callers[I].FTest := Self;
    Callers[I].FNumber := I;
    Callers[I].Start;
  end;
  for I := 0 to High(Callers) do
  begin
    Callers[I].WaitFor;
    CheckEquals('', Callers[I].Error);
    Callers[I].Free;
  end;
  CheckEquals(400, FWatch.Count);
end;

{ The callback runs where the module does, and knows who has called. }
procedure TCallbackTest.TestFromAnotherComputer;
var
  Modules: TDeployedModules;
  Server: TModuleServer;
  Remote: TRemoteModule;
  Settings: TRemoteSettings;
  Key: string;
begin
  Module('Album', ', "callbacks": ["test.who"]');
  SaveBytes(FFolder + 'modules.json', '{"version": 1, "modules": {"one": {}}}');
  Key := NewKey;
  Server := nil;
  Remote := nil;
  Modules := TDeployedModules.Create(FFolder);
  try
    Server := TModuleServer.Create(Modules, Format('{"listen": "127.0.0.1", "port": 0, "clients": {"shop": {"key": "%s", ' +
      '"modules": ["one"]}}}', [Key]));
    Settings := Default(TRemoteSettings);
    Settings.Address := Format('127.0.0.1:%d', [Server.Port]);
    Settings.Client := 'shop';
    Settings.Key := KeyOf(Key);
    Settings.Module := 'one';
    Settings.Timeout := 20000;
    Remote := TRemoteModule.Create(Settings);
    CheckEquals('test.who album ask shop 1 True', Remote.Call('ask', 'test.who'#9));
  finally
    Remote.Free;
    Server.Free;
    Modules.Free;
  end;
end;

procedure TCallbackTest.TestRegister;

  procedure Bad(const Name: string; Func: TCallbackFunction; Timeout, Max: Integer);
  begin
    try
      RegisterCallback(Name, Func, Timeout, Max);
    except
      on EModule do Exit;
    end;
    Fail('no exception for ' + Name);
  end;

begin
  Bad('', Upper, 1, 1);
  Bad('test.upper', Upper, 1, 1);
  Bad('test.new', nil, 1, 1);
  Bad('test.new', Upper, 0, 1);
  Bad('test.new', Upper, 1, 0);
  Check(not HasCallback('test.new'));
  try
    CurrentCallback;
    Fail('no exception');
  except
    on ECallback do ;
  end;
end;

initialization
  RegisterTest(TCallbackTest.Suite);
end.
